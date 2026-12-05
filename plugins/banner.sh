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

# Print a prompt-looking line (expanded PS1 with the current directory) so the
# banner reads like the output of a command run at the prompt. Bash 4.4+ can
# expand PS1 escapes with ${var@P}; older shells fall back to a plain prompt.
_bm_banner_prompt_line() {
    local ps1=${PS1-} p='' host=${HOSTNAME:-localhost}
    host=${host%%.*}
    if (( ${BASH_VERSINFO[0]:-0} > 4 ||
          ( ${BASH_VERSINFO[0]:-0} == 4 && ${BASH_VERSINFO[1]:-0} >= 4 ) )); then
        p=${ps1@P}
        # @P leaves readline's non-printing markers; they are control bytes
        # when printed as ordinary output, so remove them.
        p=${p//$'\001'/}
        p=${p//$'\002'/}
    fi
    [[ -n $p ]] || p="${USER:-user}@$host:${PWD}\$ "
    printf '%s\n' "$p"
}

bm_banner_render() {
    local art_file=${BANNER_ART_FILE:-} path='' line art c0 i=0
    local indent=8
    local -a colors=(
        $'\033[1;36m' $'\033[1;34m' $'\033[1;35m' $'\033[1;31m'
    )

    if [[ -n $art_file ]]; then
        path=$(_bm_banner_art_path "$art_file") || path=''
        if [[ -n $path ]]; then
            _bm_banner_prompt_line
            while IFS= read -r line || [[ -n $line ]]; do
                printf '%s\n' "$line"
            done < "$path"
            return 0
        fi
    fi

    # Built-in art is stored in a variable: no cat at startup. This is plain
    # startup output; it never touches PS1 or the current prompt. The art is a
    # compact mixed-case line-style figlet with a small FIXED indent (never
    # absolute centring, so resizing does not push it around the screen).
    _bm_banner_prompt_line
    c0=$'\033[0m'
    IFS= read -r -d '' art <<'BANNER' || :
 ___               _                           _
| _ )  __ _   ___ | |_    __  __   __ _   ___ | |_   ___   _ _
| _ \ / _` | (_-< | ' \  |  \/  | / _` | (_-< |  _| / -_) | '_|
|___/ \__,_| /__/ |_||_| |_|  |_| \__,_| /__/  \__| \__|  |_|
BANNER
    art=${art%$'\n'}
    while IFS= read -r line; do
        printf '%*s%s%s%s\n' "$indent" '' "${colors[i]}" "$line" "$c0"
        i=$(( (i + 1) % ${#colors[@]} ))
    done <<< "$art"
    return 0
}

bm_banner_startup() {
    bm_banner_render
}

_bm_banner_set_art() {
    local src=${1:-} root=${BM_BM_DIR:-} name dest artdir line tmp tmpdir rc status=0 attempt=0
    [[ -n $src && -n $root ]] || return 1
    # The source may live outside the install tree, but it must be a real,
    # owned, non-world-writable regular file. Copying goes through a private
    # staging directory inside the install tree; only the resulting config/art
    # path is ever used at render time (and that path is still guarded).
    [[ -f $src && ! -L $src ]] || return 1
    bm_assert_private_file "$src" || return 1

    name=${src##*/}
    name=${name//[!a-z0-9_.-]/}
    [[ -n $name && $name != . && $name != .. ]] || name="art_$$"

    artdir="$root/config/art"
    ( umask 077; mkdir -p -- "$artdir" ) || return 1
    dest="$artdir/$name"
    # Copy through a private staging directory so a read error (which a
    # pipeline would mask by only checking bm_write_file) cannot yield
    # truncated art, and a pre-created temp symlink cannot redirect the write.
    while (( attempt < 10 )); do
        attempt=$((attempt + 1))
        tmpdir="$artdir/.copy.$$.$RANDOM"
        ( umask 077; mkdir -- "$tmpdir" ) 2>/dev/null && break
        tmpdir=''
    done
    [[ -n $tmpdir ]] || return 1
    tmp="$tmpdir/data"
    ( umask 077; : > "$tmp" ) || { rm -rf -- "$tmpdir"; return 1; }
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
    rm -rf -- "$tmpdir"
    (( status == 0 )) || return 1

    bm_config_set BANNER_ART_FILE "config/art/$name"
}

bm_banner_cli() {
    local sub=${1:-}
    case $sub in
        ''|help|-h|--help)
            printf '%s\n' \
                "用法: bashmaster banner <子命令>" \
                "  preview         预览当前横幅" \
                "  set-art <文件>  设置自定义字符画（复制到安装目录）"
            return 0
            ;;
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
