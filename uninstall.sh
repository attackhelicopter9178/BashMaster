#!/usr/bin/env bash
# BashMaster uninstaller. Self-contained: never sources the installed tool.
# Pure Bash + coreutils; Bash 3.2 safe.
set -u

BM_MARKER='# bashmaster'

_bm_die() {
    printf 'uninstall.sh: %s\n' "$1" >&2
    exit 1
}

DIR=''
YES=0
while (( $# )); do
    case $1 in
        --dir)
            (( $# >= 2 )) || _bm_die '--dir requires a path'
            DIR=$2
            shift 2
            ;;
        --dir=*)
            DIR=${1#*=}
            shift
            ;;
        --yes)
            YES=1
            shift
            ;;
        -h|--help)
            printf 'usage: uninstall.sh [--dir PATH] [--yes]\n'
            exit 0
            ;;
        *)
            _bm_die "unknown argument: $1"
            ;;
    esac
done

[[ -n ${HOME:-} ]] || _bm_die 'HOME is not set'
[[ -n $DIR ]] || DIR="$HOME/.bashmaster"

# Absolute physical path, including for a target that does not exist from this
# CWD: resolve the nearest existing ancestor, then append the remaining parts.
_bm_abspath() {
    local p=$1 tail='' base parent phys
    while [[ $p == */ && $p != / ]]; do p=${p%/}; done
    while [[ ! -d $p ]]; do
        base=${p##*/}
        [[ -n $base ]] || break
        tail=/$base$tail
        parent=${p%/*}
        [[ $parent != "$p" ]] || parent=.
        p=$parent
    done
    phys=$(cd -P -- "$p" 2>/dev/null && pwd -P) || return 1
    printf '%s%s\n' "$phys" "$tail"
}

# Extract the path from the exact line install.sh writes:
#   . "<abs>/bashmaster.sh" # bashmaster
_bm_marker_path() {
    local re='^[[:space:]]*(\.|source)[[:space:]]+"([^"]+)"[[:space:]]+#[[:space:]]*bashmaster[[:space:]]*$'
    [[ $1 =~ $re ]] || return 1
    printf '%s\n' "${BASH_REMATCH[2]}"
}

# Resolve .bashrc through any symlink chain so the write replaces the real
# file (e.g. in a dotfiles repo) and leaves the link intact.
_bm_bashrc_path() {
    local path="$HOME/.bashrc" target dir parent attempts=0
    while [[ -L $path ]]; do
        (( attempts += 1 ))
        (( attempts <= 40 )) || return 1
        target=$(readlink "$path") || return 1
        [[ -n $target ]] || return 1
        if [[ $target == /* ]]; then
            path=$target
        else
            dir=${path%/*}
            [[ $dir == "$path" ]] && dir=.
            path=$(cd -P -- "$dir" 2>/dev/null && pwd -P)/$target
        fi
    done
    dir=${path%/*}
    [[ $dir == "$path" ]] && dir=.
    parent=$(cd -P -- "$dir" 2>/dev/null && pwd -P) || return 1
    printf '%s\n' "$parent/${path##*/}"
}

_bm_rewrite_bashrc() {
    local real dir tmpdir tmp line mode attempt=0
    real=$(_bm_bashrc_path) || return 1
    [[ -f $real ]] || return 0
    dir=${real%/*}
    [[ $dir == "$real" ]] && dir=.
    while (( attempt < 10 )); do
        attempt=$((attempt + 1))
        tmpdir="$dir/.bashrc.bm.$$.$RANDOM"
        ( umask 077; mkdir -- "$tmpdir" ) 2>/dev/null && break
        tmpdir=''
    done
    [[ -n $tmpdir ]] || return 1
    tmp="$tmpdir/data"
    mode=$(stat -c %a "$real" 2>/dev/null) ||
        mode=$(stat -f %Lp "$real" 2>/dev/null) || mode=''
    ( umask 077; : > "$tmp" ) || { rm -rf -- "$tmpdir"; return 1; }
    while IFS= read -r line || [[ -n $line ]]; do
        [[ $line == *"$BM_MARKER"* ]] && continue
        printf '%s\n' "$line" >> "$tmp" || { rm -rf -- "$tmpdir"; return 1; }
    done < "$real" || { rm -rf -- "$tmpdir"; return 1; }
    if [[ -n $mode ]]; then
        chmod "$mode" "$tmp" || { rm -rf -- "$tmpdir"; return 1; }
    fi
    mv -f -- "$tmp" "$real" || { rm -rf -- "$tmpdir"; return 1; }
    rmdir -- "$tmpdir" 2>/dev/null || :
}

# Relative --dir is ambiguous once the CWD changes. Canonicalise both sides
# before any guard so a relative path from a different CWD cannot silently
# clean .bashrc while leaving the real install tree behind.
home_real=$(_bm_abspath "$HOME") || _bm_die 'cannot resolve HOME'
DIR=$(_bm_abspath "$DIR") || _bm_die "cannot resolve target directory: $DIR"
[[ $DIR != / && $DIR != "$home_real" ]] ||
    _bm_die 'refusing to remove a dangerous path'

bashrc_real=$(_bm_bashrc_path) || _bm_die 'cannot resolve .bashrc'

# Guard #1: the marked line must point at this exact install. Check before any
# mutation; a mismatch means we would otherwise clean .bashrc but leave the
# install tree untouched (zero-residue violation).
if [[ -f $bashrc_real ]]; then
    while IFS= read -r _bm_line || [[ -n $_bm_line ]]; do
        [[ $_bm_line == *"$BM_MARKER"* ]] || continue
        _bm_marked=$(_bm_marker_path "$_bm_line") || continue
        if [[ $_bm_marked != "$DIR/bashmaster.sh" ]]; then
            printf 'uninstall.sh: .bashrc points to %s, not %s/bashmaster.sh; refusing to clean\n' \
                "$_bm_marked" "$DIR" >&2
            exit 1
        fi
    done < "$bashrc_real"
fi

# Guard #2: never remove a directory that is not recognisably ours. This
# blocks --dir /etc --yes from deleting system data.
if [[ -e $DIR || -L $DIR ]]; then
    [[ -d $DIR && ! -L $DIR ]] || _bm_die "target is not a directory: $DIR"
    [[ -f $DIR/config/bm.conf ]] ||
        _bm_die "refusing to remove $DIR: not a BashMaster install (config/bm.conf missing)"
    [[ -f $DIR/bashmaster.sh ]] ||
        _bm_die "refusing to remove $DIR: not a BashMaster install (bashmaster.sh missing)"
fi

# Only an interactive terminal needs confirmation; scripts/pipelines do not.
if [[ -t 0 && -t 1 ]] && (( YES == 0 )); then
    printf 'Remove BashMaster from %s (including plugins/user/)? [y/N] ' "$DIR" >&2
    IFS= read -r _bm_answer || _bm_answer=''
    case $_bm_answer in
        y|Y|yes|YES) ;;
        *) printf 'aborted\n' >&2; exit 0 ;;
    esac
fi

_bm_rewrite_bashrc || _bm_die 'cannot update .bashrc'

if [[ -e $DIR || -L $DIR ]]; then
    rm -rf -- "$DIR" || _bm_die "cannot remove $DIR"
fi

# Verify zero residue before reporting success.
if [[ -e $DIR || -L $DIR ]]; then
    _bm_die "install directory still exists: $DIR"
fi
bashdir=${bashrc_real%/*}
[[ $bashdir == "$bashrc_real" ]] && bashdir=.
for _bm_leftover in "$bashdir"/.bashrc.bm.* "$HOME"/.bashrc.bm.*; do
    [[ -e $_bm_leftover || -L $_bm_leftover ]] && _bm_die "temp file left behind: $_bm_leftover"
done
if [[ -f $bashrc_real ]]; then
    while IFS= read -r _bm_line || [[ -n $_bm_line ]]; do
        [[ $_bm_line == *"$BM_MARKER"* ]] && _bm_die 'marked line still present in .bashrc'
    done < "$bashrc_real"
fi

printf 'BashMaster uninstalled.\n'
