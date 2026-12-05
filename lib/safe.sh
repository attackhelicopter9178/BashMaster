# BashMaster safety primitives. Pure Bash, Bash 3.2 compatible, no eval.
# Directory resolution is physical: `cd -P` + `pwd -P` in a subshell.

# 0 = the physical parent directory of <path> lies inside <dir>.
bm_safe_contains() {
    local dir=$1 p=$2 dir_phys parent parent_phys
    [[ -n "$dir" && -n "$p" ]] || return 1

    dir_phys=$(cd -P -- "$dir" 2>/dev/null && pwd -P) || return 1

    parent=${p%/*}
    if [[ $parent == "$p" ]]; then
        parent=.
    elif [[ -z $parent ]]; then
        parent=/
    fi
    parent_phys=$(cd -P -- "$parent" 2>/dev/null && pwd -P) || return 1

    [[ $parent_phys == "$dir_phys" ]] && return 0
    [[ $dir_phys == / ]] && return 0
    [[ $parent_phys == "$dir_phys"/* ]] && return 0
    return 1
}

# 0 = contained + regular file + not a symlink + exists.
bm_safe_file() {
    local dir=$1 p=$2
    [[ -n "$p" ]] || return 1
    [[ -n "${p##*/}" ]] || return 1
    [[ -L $p ]] && return 1
    [[ -f $p ]] || return 1
    bm_safe_contains "$dir" "$p" || return 1
    return 0
}

# 0 = regular file, owned by the current user, not world-writable.
bm_assert_private_file() {
    local f=$1 mode last
    [[ -n "$f" && -f "$f" ]] || return 1
    [[ -O "$f" ]] || return 1

    mode=$(stat -c %a "$f" 2>/dev/null) ||
        mode=$(stat -f %Lp "$f" 2>/dev/null) || return 1
    [[ -n "$mode" ]] || return 1
    last=${mode: -1}
    case $last in
        2|3|6|7) return 1 ;;
    esac
    return 0
}

# Read stdin into a private temp directory, then atomically move the file into
# place. A directory (created with mkdir, mode 0700) is used instead of a
# predictable temp file so a pre-created symlink cannot redirect the write.
bm_write_file() {
    local dest=$1 dir='' attempt=0
    [[ -n "$dest" ]] || return 1
    while (( attempt < 10 )); do
        attempt=$((attempt + 1))
        dir="${dest}.tmp.$$.$RANDOM"
        if ( umask 077; mkdir -- "$dir" ) 2>/dev/null; then
            break
        fi
        dir=''
    done
    [[ -n $dir ]] || return 1
    if ( umask 077; cat > "$dir/data" ); then
        if mv -f -- "$dir/data" "$dest"; then
            rmdir -- "$dir" 2>/dev/null || :
            return 0
        fi
    fi
    rm -rf -- "$dir"
    return 1
}

# Lock directory is <lockfile>.d, holding a file with the owner's pid.
bm_lock_acquire() {
    local lockfile=$1 lockdir="${1}.d" pid attempts=0 missing=0
    [[ -n "$lockfile" ]] || return 1
    while (( attempts < 4 )); do
        attempts=$((attempts + 1))
        if ( umask 077; mkdir -- "$lockdir" 2>/dev/null && printf '%s\n' "$$" > "$lockdir/pid" ); then
            return 0
        fi
        pid=$(cat "$lockdir/pid" 2>/dev/null)
        if [[ -z "$pid" || ! $pid =~ ^[0-9]+$ ]]; then
            # Owner may still be between mkdir and writing its pid. Give it a
            # few bounded retries (no sleep) before reclaiming a broken lock.
            if (( missing < 2 )); then
                missing=$((missing + 1))
                continue
            fi
        elif kill -0 "$pid" 2>/dev/null; then
            return 1
        fi
        rm -rf -- "$lockdir" 2>/dev/null || return 1
        missing=0
    done
    return 1
}

bm_lock_release() {
    local lockfile=$1 lockdir="${1}.d" pid
    [[ -n "$lockfile" ]] || return 1
    [[ -d "$lockdir" ]] || return 1
    pid=$(cat "$lockdir/pid" 2>/dev/null)
    [[ $pid == "$$" ]] || return 1
    rm -rf -- "$lockdir"
}
