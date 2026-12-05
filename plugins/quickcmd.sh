# Built-in quickcmd plugin. Pure Bash, Bash 3.2 compatible, no runtime
# dependencies. Command text is displayed as literal data and is never handed
# to the shell on its own. It is executed only when the user explicitly runs a
# slot through the bmq menu / `quickcmd run`, which uses `builtin eval` in the
# current shell.
BM_PLUGIN_NAME="quickcmd"
BM_PLUGIN_VERSION="1.0.0"

# Indexed arrays (no associative arrays); valid slots are 1..10.
_BM_QC_LABEL=()
_BM_QC_COMMAND=()
_BM_QC_COMMENT=()

bm_quickcmd_init() {
    bm_config_register_keys QUICKCMD_STARTUP_SHOW
}

# Resolve config/quickcmd.tsv under the install directory. Symlinks are
# rejected and an existing data file must be private (not world-writable).
_bm_quickcmd_data_path() {
    local root=${BM_BM_DIR:-} dir path
    [[ -n $root && -d $root ]] || return 1
    dir="$root/config"
    [[ -L $dir ]] && return 1
    [[ -d $dir ]] || return 1
    bm_safe_contains "$root" "$dir" || return 1
    path="$dir/quickcmd.tsv"
    [[ -L $path ]] && return 1
    if [[ -e $path ]]; then
        bm_assert_private_file "$path" || return 1
    fi
    printf '%s\n' "$path"
}

_bm_quickcmd_ensure_dir() {
    local root=${BM_BM_DIR:-} dir
    [[ -n $root && -d $root ]] || return 1
    dir="$root/config"
    [[ -L $dir ]] && return 1
    ( umask 077; mkdir -p -- "$dir" ) || return 1
    bm_safe_contains "$root" "$dir" || return 1
}

# Load the data file into the arrays. Unknown/out-of-range/duplicate slots are
# ignored; a missing file simply means no entries.
_bm_quickcmd_read() {
    local path idx label cmd note
    _BM_QC_LABEL=()
    _BM_QC_COMMAND=()
    _BM_QC_COMMENT=()
    path=$(_bm_quickcmd_data_path) || return 1
    [[ -f $path ]] || return 0
    while IFS=$'\t' read -r idx label cmd note || [[ -n $idx ]]; do
        [[ $idx =~ ^[0-9]+$ ]] || continue
        idx=$((10#$idx))
        (( idx >= 1 && idx <= 10 )) || continue
        [[ -z ${_BM_QC_LABEL[$idx]+x} ]] || continue
        _BM_QC_LABEL[$idx]=$label
        _BM_QC_COMMAND[$idx]=$cmd
        _BM_QC_COMMENT[$idx]=$note
    done < "$path"
    return 0
}

_bm_quickcmd_write() {
    local path i
    path=$(_bm_quickcmd_data_path) || return 1
    {
        for ((i=1; i<=10; i++)); do
            [[ -n ${_BM_QC_LABEL[$i]+x} ]] || continue
            printf '%s\t%s\t%s\t%s\n' "$i" \
                "${_BM_QC_LABEL[$i]}" "${_BM_QC_COMMAND[$i]}" "${_BM_QC_COMMENT[$i]-}"
        done
    } | bm_write_file "$path"
}

# Read-modify-write under one lock. <callback> receives the remaining args and
# mutates the arrays; the file is rewritten only when the callback succeeds.
_bm_quickcmd_mutate() {
    local callback=$1 path lock status
    shift
    _bm_quickcmd_ensure_dir || return 1
    path=$(_bm_quickcmd_data_path) || return 1
    lock="$path.lock"
    bm_lock_acquire "$lock" || return 1
    status=0
    _bm_quickcmd_read || status=1
    if (( status == 0 )); then
        "$callback" "$@" || status=$?
    fi
    if (( status == 0 )); then
        _bm_quickcmd_write || status=$?
    fi
    bm_lock_release "$lock"
    return "$status"
}

_bm_quickcmd_valid_field() {
    local v=${1:-}
    [[ $v != *$'\t'* && $v != *$'\n'* && $v != *$'\r'* ]]
}

_bm_quickcmd_valid_slot() {
    local n=${1:-}
    [[ $n =~ ^[0-9]+$ ]] || return 1
    n=$((10#$n))
    (( n >= 1 && n <= 10 ))
}

_bm_quickcmd_do_add() {
    local label=$1 cmd=$2 note=${3:-} i slot=0
    _bm_quickcmd_valid_field "$label" && _bm_quickcmd_valid_field "$cmd" &&
        _bm_quickcmd_valid_field "$note" || return 1
    [[ -n $label && -n $cmd ]] || return 1
    for ((i=1; i<=10; i++)); do
        if [[ -z ${_BM_QC_LABEL[$i]+x} ]]; then
            slot=$i
            break
        fi
    done
    (( slot > 0 )) || return 1
    _BM_QC_LABEL[$slot]=$label
    _BM_QC_COMMAND[$slot]=$cmd
    _BM_QC_COMMENT[$slot]=$note
}

_bm_quickcmd_do_remove() {
    local n
    _bm_quickcmd_valid_slot "${1:-}" || return 1
    n=$((10#$1))
    unset "_BM_QC_LABEL[$n]" "_BM_QC_COMMAND[$n]" "_BM_QC_COMMENT[$n]"
}

_bm_quickcmd_do_edit() {
    local n=${1:-} key value
    shift
    _bm_quickcmd_valid_slot "$n" || return 1
    n=$((10#$n))
    [[ -n ${_BM_QC_LABEL[$n]+x} ]] || return 1
    while (($#)); do
        (($# >= 2)) || return 1
        key=$1
        value=$2
        shift 2
        _bm_quickcmd_valid_field "$value" || return 1
        case $key in
            --label)
                # Empty fields collapse under IFS=$'\t' read, shifting columns.
                [[ -n $value ]] || return 1
                _BM_QC_LABEL[$n]=$value
                ;;
            --command)
                [[ -n $value ]] || return 1
                _BM_QC_COMMAND[$n]=$value
                ;;
            --comment) _BM_QC_COMMENT[$n]=$value ;;
            *) return 1 ;;
        esac
    done
}

_bm_quickcmd_print() {
    local i label cmd note
    for ((i=1; i<=10; i++)); do
        [[ -n ${_BM_QC_LABEL[$i]+x} ]] || continue
        label=${_BM_QC_LABEL[$i]}
        cmd=${_BM_QC_COMMAND[$i]}
        note=${_BM_QC_COMMENT[$i]-}
        if [[ -n $note ]]; then
            printf '%2d. %s  %s  # %s\n' "$i" "$label" "$cmd" "$note"
        else
            printf '%2d. %s  %s\n' "$i" "$label" "$cmd"
        fi
    done
    return 0
}

bm_quickcmd_render() {
    _bm_quickcmd_read || return 1
    _bm_quickcmd_print
}

_bm_quickcmd_has_entries() {
    local i
    for ((i=1; i<=10; i++)); do
        [[ -n ${_BM_QC_LABEL[$i]+x} ]] && return 0
    done
    return 1
}

# Execute slot <n> in the current shell. The command text is user-managed
# data; execution is opt-in via bmq/quickcmd run and is documented as such.
_bm_quickcmd_run() {
    local n=${1:-} cmd
    _bm_quickcmd_valid_slot "$n" || {
        printf 'quickcmd: 序号需为 1-10\n' >&2
        return 1
    }
    n=$((10#$n))
    _bm_quickcmd_read || {
        printf 'quickcmd: 无法读取快捷命令数据\n' >&2
        return 1
    }
    [[ -n ${_BM_QC_LABEL[$n]+x} ]] || {
        printf 'quickcmd: 第 %s 条不存在\n' "$n" >&2
        return 1
    }
    cmd=${_BM_QC_COMMAND[$n]}
    [[ -n $cmd ]] || {
        printf 'quickcmd: 第 %s 条命令为空\n' "$n" >&2
        return 1
    }
    printf 'bashmaster: 运行 %s\n' "$cmd" >&2
    builtin eval "$cmd"
}

# Interactive menu used by bare `bmq`: 0 exits, 1-10 runs the slot.
_bm_quickcmd_menu() {
    local choice
    _bm_quickcmd_read || {
        printf 'quickcmd: 无法读取快捷命令数据\n' >&2
        return 1
    }
    if ! _bm_quickcmd_has_entries; then
        printf 'quickcmd: 还没有快捷命令。添加示例:\n' >&2
        printf '  bashmaster quickcmd add "磁盘" -- "df -h" --comment "查看磁盘用量"\n' >&2
        return 0
    fi
    _bm_quickcmd_print
    printf ' 0. 退出\n'
    # Non-interactive stdin (pipe/script) only lists; never blocks.
    if [[ ! -t 0 ]]; then
        return 0
    fi
    while :; do
        printf '请选择 [0-10]: '
        IFS= read -r choice || return 0
        case $choice in
            0|'') return 0 ;;
        esac
        if _bm_quickcmd_valid_slot "$choice" &&
           [[ -n ${_BM_QC_LABEL[$((10#$choice))]+x} ]]; then
            _bm_quickcmd_run "$choice"
            return $?
        fi
        printf 'quickcmd: 无效选择，请输入 0-10\n' >&2
    done
}

bm_quickcmd_startup() {
    [[ ${QUICKCMD_STARTUP_SHOW:-} == 1 ]] || return 0
    bm_quickcmd_render
}

bm_quickcmd_cli() {
    local sub=${1:-} label cmd note='' val rendered
    case $sub in
        ''|help|-h|--help)
            printf '%s\n' \
                "用法: bashmaster quickcmd <子命令>" \
                "  add <标签> -- <命令> [--comment <说明>]" \
                "  remove <序号>" \
                "  edit <序号> [--label <标签>] [--command <命令>] [--comment <说明>]" \
                "  list | show          列出快捷命令" \
                "  menu                 交互菜单（bmq）：0 退出，1-10 执行" \
                "  run <序号>           直接执行第 n 条" \
                "  startup on|off       开关新终端启动时自动列出"
            return 0
            ;;
        add)
            # Accept both the documented `add <label> -- <command> ...` form
            # and the more natural `add <label> <command> ...` form. The `--`
            # is optional because commands starting with `-` are uncommon here.
            if (($# < 3)); then
                printf 'quickcmd: 用法: add <标签> [--] <命令> [--comment <说明>]\n' >&2
                return 1
            fi
            label=$2
            shift 2
            [[ ${1:-} == -- ]] && shift
            if (($# < 1)); then
                printf 'quickcmd: 缺少命令\n' >&2
                return 1
            fi
            cmd=$1
            shift
            if (($#)); then
                if (($# == 2)) && [[ $1 == --comment ]]; then
                    note=$2
                else
                    printf 'quickcmd: 用法: add <标签> [--] <命令> [--comment <说明>]\n' >&2
                    return 1
                fi
            fi
            # Explain rejected input instead of failing silently: the data file
            # is one TSV line per entry, so tab/newline/CR fields cannot be kept.
            if ! _bm_quickcmd_valid_field "$label" ||
               ! _bm_quickcmd_valid_field "$cmd" ||
               ! _bm_quickcmd_valid_field "$note"; then
                printf 'quickcmd: 标签、命令和说明不能包含制表符、换行或回车\n' >&2
                return 1
            fi
            if [[ -z $label || -z $cmd ]]; then
                printf 'quickcmd: 标签和命令不能为空\n' >&2
                return 1
            fi
            if ! _bm_quickcmd_mutate _bm_quickcmd_do_add "$label" "$cmd" "$note"; then
                printf 'quickcmd: 添加失败（最多 10 条，且数据文件需可写）\n' >&2
                return 1
            fi
            ;;
        remove)
            if (($# != 2)); then
                printf 'quickcmd: usage: remove <n>\n' >&2
                return 1
            fi
            if ! _bm_quickcmd_mutate _bm_quickcmd_do_remove "$2"; then
                printf 'quickcmd: 删除失败（序号需为 1-10，且该条目前存在）\n' >&2
                return 1
            fi
            ;;
        edit)
            if (($# < 2)); then
                printf 'quickcmd: usage: edit <n> [--label <l>] [--command <c>] [--comment <note>]\n' >&2
                return 1
            fi
            shift
            if ! _bm_quickcmd_mutate _bm_quickcmd_do_edit "$@"; then
                printf 'quickcmd: 编辑失败（序号需为 1-10，字段不能为空或含制表符/换行）\n' >&2
                return 1
            fi
            ;;
        list|show)
            rendered=$(bm_quickcmd_render) ||
                { printf 'quickcmd: 无法读取快捷命令数据\n' >&2; return 1; }
            if [[ -n $rendered ]]; then
                printf '%s\n' "$rendered"
            else
                # Explicit invocation (bmq/list/show) explains the empty state;
                # the startup hook stays silent so every new shell is clean.
                printf 'quickcmd: 还没有快捷命令。添加示例:\n' >&2
                printf '  bashmaster quickcmd add "磁盘" -- "df -h" --comment "查看磁盘用量"\n' >&2
            fi
            ;;
        menu)
            _bm_quickcmd_menu
            ;;
        run)
            if (($# != 2)); then
                printf 'quickcmd: usage: run <n>\n' >&2
                return 1
            fi
            _bm_quickcmd_run "$2"
            ;;
        startup)
            if (($# != 2)); then
                printf 'quickcmd: usage: startup on|off\n' >&2
                return 1
            fi
            case ${2:-} in
                on)  val=1 ;;
                off) val=0 ;;
                *)
                    printf 'quickcmd: usage: startup on|off\n' >&2
                    return 1
                    ;;
            esac
            bm_config_set QUICKCMD_STARTUP_SHOW "$val"
            ;;
        *)
            printf 'quickcmd: unknown subcommand: %s\n' "$sub" >&2
            return 1
            ;;
    esac
}
