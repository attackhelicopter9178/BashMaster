#!/usr/bin/env bash
# BashMaster installer. Self-contained: it runs before the tool is copied, so
# it must not source anything from lib/. Pure Bash + coreutils; Bash 3.2 safe.
set -u

BM_MARKER='# bashmaster'

_bm_die() {
    printf 'install.sh: %s\n' "$1" >&2
    exit 1
}

# Resolve the source (repository) directory physically from BASH_SOURCE.
_src=${BASH_SOURCE[0]}
if [[ $_src == */* ]]; then
    _src_dir=${_src%/*}
else
    _src_dir=.
fi
SRC_DIR=$(cd -P -- "$_src_dir" 2>/dev/null && pwd -P) || _bm_die 'cannot resolve source directory'

DIR=''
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
        -h|--help)
            printf 'usage: install.sh [--dir PATH]\n'
            exit 0
            ;;
        *)
            _bm_die "unknown argument: $1"
            ;;
    esac
done

[[ -n ${HOME:-} ]] || _bm_die 'HOME is not set'
[[ -n $DIR ]] || DIR="$HOME/.bashmaster"

# The path is embedded inside double quotes in .bashrc; reject metacharacters
# that could turn it into code when the file is sourced later. Re-check after
# resolving a relative --dir, since the CWD may itself contain such characters.
_bm_check_path_safe() {
    case $1 in
        *$'\n'|*'"'|*$'$'|*'`'|*'\')
            _bm_die 'install path contains characters unsafe for .bashrc' ;;
    esac
}
_bm_check_path_safe "$DIR"

# A non-empty target that is not ours is user data: never overwrite it.
if [[ -e $DIR || -L $DIR ]]; then
    [[ -d $DIR && ! -L $DIR ]] || _bm_die "target exists but is not a directory: $DIR"
    _bm_nonempty=0
    for _bm_entry in "$DIR"/* "$DIR"/.[!.]* "$DIR"/..?*; do
        if [[ -e $_bm_entry || -L $_bm_entry ]]; then
            _bm_nonempty=1
            break
        fi
    done
    if (( _bm_nonempty )) && [[ ! -f $DIR/config/bm.conf ]]; then
        _bm_die "target is non-empty and not a BashMaster install: $DIR"
    fi
fi

# Copy the tool. plugins/user/ is intentionally skipped so upgrades keep
# user-written plugins; config/bm.conf is likewise created only once.
mkdir -p -- "$DIR/lib" "$DIR/plugins/user" "$DIR/config/art" ||
    _bm_die "cannot create directories under $DIR"

# A relative --dir is interpreted against the installer's CWD, but .bashrc is
# sourced later from arbitrary directories. Resolve it to a physical absolute
# path now and use that canonical value for every remaining operation.
DIR=$(cd -P -- "$DIR" 2>/dev/null && pwd -P) ||
    _bm_die "cannot resolve install directory: $DIR"
_bm_check_path_safe "$DIR"

cp -R -- "$SRC_DIR/bashmaster.sh" "$SRC_DIR/install.sh" "$SRC_DIR/uninstall.sh" "$DIR/" ||
    _bm_die 'cannot copy the entry point and scripts'
cp -R -- "$SRC_DIR/lib/." "$DIR/lib/" || _bm_die 'cannot copy lib/'
for _bm_plugin in "$SRC_DIR"/plugins/*.sh; do
    [[ -f $_bm_plugin ]] || continue
    cp -R -- "$_bm_plugin" "$DIR/plugins/" || _bm_die 'cannot copy plugins/'
done

# Warn at install time about PATH-level collisions. Interactive functions and
# aliases cannot be seen from this script; bashmaster.sh checks those at shell
# startup and skips the conflicting shortcut there.
for _bm_short in bashmaster bm bmq; do
    _bm_kind=$(type -t "$_bm_short" 2>/dev/null) || _bm_kind=''
    [[ -z $_bm_kind ]] || printf 'install.sh: 警告: %s 已是 %s；shell 启动时会保留它并跳过同名短命令\n' \
        "$_bm_short" "$_bm_kind" >&2
done

if [[ ! -f $DIR/config/bm.conf ]]; then
    ( umask 077; printf '%s\n' \
        'BM_ENABLED_PLUGINS="banner quickcmd autocomplete"' \
        'BANNER_ART_FILE=""' \
        'QUICKCMD_STARTUP_SHOW=0' > "$DIR/config/bm.conf" ) ||
        _bm_die 'cannot write config/bm.conf'
fi

# Resolve .bashrc through any symlink chain: the write must replace the real
# file (e.g. in a dotfiles repo), never the link itself.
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

# Drop every marked line, then append exactly one. The private temp file lives
# beside the resolved target so mv is atomic on the same filesystem. The
# original permission bits are restored only after writing, just before mv:
# restoring 0400 earlier would block the subsequent appends to the temp file.
_bm_rewrite_bashrc() {
    local add=${1:-} real dir tmpdir tmp line mode attempt=0
    real=$(_bm_bashrc_path) || return 1
    dir=${real%/*}
    [[ $dir == "$real" ]] && dir=.
    [[ -d $dir ]] || mkdir -p -- "$dir" || return 1
    while (( attempt < 10 )); do
        attempt=$((attempt + 1))
        tmpdir="$dir/.bashrc.bm.$$.$RANDOM"
        ( umask 077; mkdir -- "$tmpdir" ) 2>/dev/null && break
        tmpdir=''
    done
    [[ -n $tmpdir ]] || return 1
    tmp="$tmpdir/data"
    mode=''
    if [[ -f $real ]]; then
        mode=$(stat -c %a "$real" 2>/dev/null) ||
            mode=$(stat -f %Lp "$real" 2>/dev/null) || mode=''
    fi
    ( umask 077; : > "$tmp" ) || { rm -rf -- "$tmpdir"; return 1; }
    if [[ -f $real ]]; then
        while IFS= read -r line || [[ -n $line ]]; do
            [[ $line == *"$BM_MARKER"* ]] && continue
            printf '%s\n' "$line" >> "$tmp" || { rm -rf -- "$tmpdir"; return 1; }
        done < "$real" || { rm -rf -- "$tmpdir"; return 1; }
    fi
    if [[ -n $add ]]; then
        printf '%s\n' "$add" >> "$tmp" || { rm -rf -- "$tmpdir"; return 1; }
    fi
    if [[ -n $mode ]]; then
        chmod "$mode" "$tmp" || { rm -rf -- "$tmpdir"; return 1; }
    fi
    mv -f -- "$tmp" "$real" || { rm -rf -- "$tmpdir"; return 1; }
    rmdir -- "$tmpdir" 2>/dev/null || :
}

_bm_rewrite_bashrc ". \"$DIR/bashmaster.sh\" $BM_MARKER" ||
    _bm_die 'cannot update .bashrc'

printf 'BashMaster installed to %s\n' "$DIR"
printf 'Activate this shell now:  source ~/.bashrc\n'
printf 'Or open a new terminal. Then run: bashmaster help\n'
