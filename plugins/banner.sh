# Built-in banner plugin. Pure Bash, Bash 3.2 compatible, no eval, no runtime
# dependencies. All output goes through bm_banner_render, so a user plugin at
# plugins/user/banner.sh can source this file and redefine just that function.
BM_PLUGIN_NAME="banner"
BM_PLUGIN_VERSION="1.0.0"

bm_banner_init() {
    bm_config_register_keys BANNER_ART_FILE
}

# Resolve a configured art path and apply the path/permission guards.
# Prints the absolute path on success.
_bm_banner_art_path() {
    local p=${1:-} root=${BM_BM_DIR:-}
    [[ -n $p && -n $root ]] || return 1
    [[ $p == /* ]] || p="$root/$p"
    [[ -L $p ]] && return 1
    bm_safe_contains "$root" "$p" || return 1
    bm_assert_private_file "$p" || return 1
    printf '%s\n' "$p"
}

bm_banner_render() {
    local art_file=${BANNER_ART_FILE:-} path='' line art c1 c0

    if [[ -n $art_file ]]; then
        path=$(_bm_banner_art_path "$art_file") || path=''
        if [[ -n $path ]]; then
            while IFS= read -r line || [[ -n $line ]]; do
                printf '%s\n' "$line"
            done < "$path"
            return 0
        fi
    fi

    # Built-in art is stored in a variable: no cat at startup.
    c1=$'\033[1;36m'
    c0=$'\033[0m'
    IFS= read -r -d '' art <<'BANNER' || :
 ____                        _     _
|  _ \  __ _  ___  ___  ___ | |__ | | __
| |_) |/ _` |/ __|/ _ \/ _ \| '_ \| |/ /
|  _ <| (_| |\__ \  __/ (_) | |_) |   <
|_| \_\\__, ||___/\___|\___/|_.__/|_|\_\
       |___/
BANNER
    art=${art%$'\n'}
    printf '%s%s%s\n' "$c1" "$art" "$c0"
    printf '%s  BashMaster  %s\n' "$c1" "$c0"
}

bm_banner_startup() {
    bm_banner_render
}

_bm_banner_set_art() {
    local src=${1:-} root=${BM_BM_DIR:-} name dest artdir line tmp rc status=0
    [[ -n $src && -n $root ]] || return 1
    [[ -f $src && ! -L $src ]] || return 1
    bm_safe_contains "$root" "$src" || return 1
    bm_assert_private_file "$src" || return 1

    name=${src##*/}
    name=${name//[!a-z0-9_.-]/}
    [[ -n $name && $name != . && $name != .. ]] || name="art_$$"

    artdir="$root/config/art"
    ( umask 077; mkdir -p -- "$artdir" ) || return 1
    dest="$artdir/$name"
    # Copy through a private staging file so a read error (which a pipeline
    # would mask by only checking bm_write_file) cannot yield truncated art.
    tmp="$dest.copy.$$"
    rm -f -- "$tmp" || return 1
    ( umask 077; : > "$tmp" ) || return 1
    while :; do
        IFS= read -r line
        rc=$?
        (( rc > 128 )) && { status=1; break; }
        (( rc != 0 )) && [[ -z $line ]] && break
        printf '%s\n' "$line" >> "$tmp" || { status=1; break; }
        (( rc != 0 )) && break
    done < "$src"
    if (( status == 0 )); then
        bm_write_file "$dest" < "$tmp" || status=1
    fi
    rm -f -- "$tmp"
    (( status == 0 )) || return 1

    bm_config_set BANNER_ART_FILE "config/art/$name"
}

bm_banner_cli() {
    local sub=${1:-}
    case $sub in
        preview)
            bm_banner_render
            ;;
        set-art)
            _bm_banner_set_art "${2:-}"
            ;;
        *)
            printf 'banner: unknown subcommand: %s\n' "$sub" >&2
            return 1
            ;;
    esac
}
