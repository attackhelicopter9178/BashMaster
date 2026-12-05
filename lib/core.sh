# BashMaster core: plugin registry, hook dispatch and CLI dispatch.
# Pure Bash, Bash 3.2 compatible, no eval, no runtime external dependencies.

# 0 = <name> matches ^[a-z][a-z0-9_]*$
bm_plugin_is_valid_name() {
    local name=${1:-}
    [[ -n $name && $name =~ ^[a-z][a-z0-9_]*$ ]]
}

# 0 = <name> is one of the whitespace-separated BM_ENABLED_PLUGINS words.
# Uses read -a (not unquoted expansion) so config text cannot glob.
_bm_is_enabled() {
    local want=${1:-} n
    local -a names=()
    read -r -a names <<< "${BM_ENABLED_PLUGINS:-}"
    ((${#names[@]})) || return 1
    for n in "${names[@]}"; do
        [[ $n == "$want" ]] && return 0
    done
    return 1
}

# Register built-in keys, apply defaults, then read config/bm.conf if present.
# Callers must have sourced safe.sh, config.sh and this file first.
bm_core_bootstrap() {
    local cfg cfgdir out='' k v
    bm_config_register_keys BM_ENABLED_PLUGINS BANNER_ART_FILE QUICKCMD_STARTUP_SHOW
    bm_config_defaults
    if [[ -z ${BM_BM_DIR:-} ]]; then
        printf 'bashmaster: cannot determine install directory\n' >&2
        return 1
    fi
    cfg="$BM_BM_DIR/config/bm.conf"
    cfgdir=${cfg%/*}
    if [[ -e $cfg || -L $cfg ]]; then
        bm_config_load "$cfg" || {
            printf 'bashmaster: cannot load config: %s\n' "$cfg" >&2
            return 1
        }
        return 0
    fi

    # Missing config must not leave BM_CONFIG_FILE empty: every config write
    # would then fail silently. Rebuild defaults in the install tree so the
    # CLI keeps working and has a real file to write.
    if [[ -L $cfgdir ]] || ! bm_safe_contains "$BM_BM_DIR" "$cfgdir"; then
        printf 'bashmaster: unsafe config directory: %s\n' "$cfgdir" >&2
        return 1
    fi
    if ! ( umask 077; mkdir -p -- "$cfgdir" ); then
        printf 'bashmaster: cannot create config directory: %s\n' "$cfgdir" >&2
        return 1
    fi
    for k in "${BM_CONFIG_KEYS[@]}"; do
        v=${!k}
        out+="${k}=\"${v}\""$'\n'
    done
    printf '%s' "$out" | bm_write_file "$cfg" || {
        printf 'bashmaster: cannot write default config: %s\n' "$cfg" >&2
        return 1
    }
    bm_config_load "$cfg" || {
        printf 'bashmaster: cannot load rebuilt config: %s\n' "$cfg" >&2
        return 1
    }
    return 0
}

# Load plugin <name>: user override first, then built-in. The path and the
# file's permissions are validated before the plugin is sourced as code.
bm_plugin_load() {
    local name=${1:-} candidate
    bm_plugin_is_valid_name "$name" || return 1
    for candidate in "${BM_BM_DIR:-}/plugins/user/$name.sh" "${BM_BM_DIR:-}/plugins/$name.sh"; do
        if bm_safe_file "$BM_BM_DIR" "$candidate" && bm_assert_private_file "$candidate"; then
            BM_PLUGIN_NAME=
            source "$candidate" || return 1
            [[ ${BM_PLUGIN_NAME:-} == "$name" ]] || return 1
            return 0
        fi
    done
    return 1
}

# Call bm_<name>_init for each enabled plugin, in BM_ENABLED_PLUGINS order.
bm_plugin_init_all() {
    local name hook
    local -a names=()
    read -r -a names <<< "${BM_ENABLED_PLUGINS:-}"
    ((${#names[@]})) || return 0
    for name in "${names[@]}"; do
        bm_plugin_is_valid_name "$name" || continue
        bm_plugin_load "$name" || continue
        hook="bm_${name}_init"
        if declare -F "$hook" >/dev/null; then
            "$hook" || return 1
        fi
    done
    return 0
}

# Call bm_<name>_startup for each enabled plugin that defines the hook.
bm_plugin_startup_all() {
    local name hook
    local -a names=()
    read -r -a names <<< "${BM_ENABLED_PLUGINS:-}"
    ((${#names[@]})) || return 0
    for name in "${names[@]}"; do
        bm_plugin_is_valid_name "$name" || continue
        hook="bm_${name}_startup"
        if declare -F "$hook" >/dev/null; then
            "$hook" || return 1
        fi
    done
    return 0
}

bm_cli_dispatch() {
    local cmd=${1:-} name hook newlist seen k f status
    local -a names=() shown=()
    case $cmd in
        version)
            printf '%s\n' "${BM_VERSION:-}"
            return 0
            ;;
        ''|help|-h|--help)
            printf '%s\n' \
                "BashMaster ${BM_VERSION:-}" \
                "" \
                "用法: bashmaster <命令> [参数]" \
                "      bm <命令> [参数]              bm 是 bashmaster 的简写" \
                "      直接输入 bashmaster 或 bm    显示本帮助" \
                "" \
                "核心命令:" \
                "  list                          列出插件及启用状态" \
                "  enable <插件>                 启用插件" \
                "  disable <插件>                停用插件" \
                "  config [get|set] <键> [值]    读取或修改白名单配置" \
                "  version                       显示版本" \
                "  help                          显示本帮助" \
                "" \
                "内置插件:" \
                "  banner preview                预览横幅" \
                "  banner set-art <文件>         设置自定义字符画" \
                "  quickcmd add <标签> -- <命令> [--comment <说明>]" \
                "  quickcmd remove <序号>        删除一条快捷命令" \
                "  quickcmd edit <序号> ...      编辑一条快捷命令" \
                "  quickcmd list | show          列出快捷命令" \
                "  quickcmd menu | bmq           交互菜单：0 退出，1-10 执行" \
                "  quickcmd run <序号>           直接执行第 n 条（bmq <序号>）" \
                "  quickcmd startup on|off       开关新终端启动时自动列出" \
                "  autocomplete status           查看补全状态" \
                "  autocomplete test <前缀>      预览补全结果" \
                "  autocomplete on               当前 shell 重新绑定右箭头" \
                "  autocomplete off              当前 shell 恢复右箭头" \
                "  autocomplete ghost on|off     开关实验性行内灰色提示" \
                "" \
                "提示:" \
                "  在行尾按右方向键 -> 用历史命令补全当前行。" \
                "  例: bashmaster quickcmd add \"磁盘\" -- \"df -h\" --comment \"查看磁盘用量\""
            return 0
            ;;
        list)
            for f in "${BM_BM_DIR:-}"/plugins/*.sh "${BM_BM_DIR:-}"/plugins/user/*.sh; do
                [[ -f $f ]] || continue
                name=${f##*/}
                name=${name%.sh}
                bm_plugin_is_valid_name "$name" || continue
                seen=0
                if ((${#shown[@]})); then
                    for k in "${shown[@]}"; do
                        if [[ $k == "$name" ]]; then seen=1; break; fi
                    done
                fi
                (( seen )) && continue
                shown+=( "$name" )
            done
            if ((${#shown[@]})); then
                for name in "${shown[@]}"; do
                    if _bm_is_enabled "$name"; then status=enabled; else status=disabled; fi
                    printf '%s\t%s\n' "$name" "$status"
                done
            fi
            return 0
            ;;
        enable|disable)
            name=${2:-}
            if ! bm_plugin_is_valid_name "$name"; then
                printf 'bashmaster: invalid plugin name: %s\n' "$name" >&2
                return 1
            fi
            if [[ $cmd == enable &&
                  ! -f ${BM_BM_DIR:-}/plugins/$name.sh &&
                  ! -f ${BM_BM_DIR:-}/plugins/user/$name.sh ]]; then
                printf 'bashmaster: plugin not found: %s\n' "$name" >&2
                return 1
            fi
            read -r -a names <<< "${BM_ENABLED_PLUGINS:-}"
            newlist=''
            seen=0
            if ((${#names[@]})); then
                for k in "${names[@]}"; do
                    if [[ $k == "$name" ]]; then
                        seen=1
                        [[ $cmd == disable ]] && continue
                    fi
                    newlist+="${newlist:+ }$k"
                done
            fi
            if [[ $cmd == enable && $seen -eq 0 ]]; then
                newlist+="${newlist:+ }$name"
            fi
            bm_config_set BM_ENABLED_PLUGINS "$newlist" || return 1
            return 0
            ;;
        config)
            case ${2:-} in
                get)
                    bm_config_get "${3:-}" || return 1
                    ;;
                set)
                    if (($# < 4)); then
                        printf 'bashmaster: config set needs a key and a value\n' >&2
                        return 1
                    fi
                    bm_config_set "$3" "$4" || return 1
                    ;;
                '')
                    if ((${#BM_CONFIG_KEYS[@]})); then
                        for k in "${BM_CONFIG_KEYS[@]}"; do
                            printf '%s=%s\n' "$k" "${!k}"
                        done
                    fi
                    ;;
                *)
                    printf 'bashmaster: unknown config action: %s\n' "$2" >&2
                    return 1
                    ;;
            esac
            return 0
            ;;
        *)
            if bm_plugin_is_valid_name "$cmd" && _bm_is_enabled "$cmd"; then
                hook="bm_${cmd}_cli"
                if declare -F "$hook" >/dev/null; then
                    shift
                    "$hook" "$@"
                    return $?
                fi
            fi
            printf 'bashmaster: unknown command: %s\n' "$cmd" >&2
            return 1
            ;;
    esac
}
