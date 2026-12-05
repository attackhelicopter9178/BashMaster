# Built-in autocomplete plugin. The normal path is pure Bash with no eval and
# no runtime external dependencies. The plugin requires Bash 4.0+ (bind -x /
# READLINE_LINE); the rest of the base stays Bash 3.2 compatible, so it
# disables itself at runtime. The optional ghost mode is opt-in and is the only
# part that generates per-key functions and uses a short-lived helper job.
BM_PLUGIN_NAME="autocomplete"
BM_PLUGIN_VERSION="1.0.0"

bm_autocomplete_init() {
    bm_config_register_keys AUTOCOMPLETE_GHOST
}

# 0 = supported. Default major is BASH_VERSINFO[0]; 4.0+ is required.
_bm_autocomplete_supported() {
    local major=${1-${BASH_VERSINFO[0]-0}}
    if [[ ! $major =~ ^[0-9]+$ ]]; then
        return 1
    fi
    if (( 10#$major >= 4 )); then
        return 0
    fi
    return 1
}

# Read `history` output on stdin and print normalized candidates, one per line,
# oldest to newest. `history` prefixes each entry's first line with a line
# number: `%5d` followed by two spaces, e.g. "    2  git push origin main". A
# multi-line entry is numbered only on its first line; its continuation lines
# are raw. History numbers are always consecutive (even after erasedups or
# `history -d`), so a line is a real new entry only when its number is the
# previous number + 1; any other line (raw, or numbered-looking but out of
# sequence) is a continuation and the whole entry is dropped. The captured
# command is taken verbatim (no trimming, which would alter real leading
# spaces). Empty entries and entries containing a control character (CR, ESC,
# ...) are dropped too.
_bm_autocomplete_parse() {
    local line entry='' have=0 multiline=0 bad=0 prev=-1 n
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line =~ ^[[:space:]]*([0-9]+)[[:space:]]{2}(.*)$ ]]; then
            n=$((10#${BASH_REMATCH[1]}))
            if (( prev < 0 || n == prev + 1 )); then
                if (( have )) && (( ! multiline && ! bad )) && [[ -n $entry ]]; then
                    printf '%s\n' "$entry"
                fi
                entry=${BASH_REMATCH[2]}
                have=1
                multiline=0
                bad=0
                prev=$n
                if [[ $entry == *[[:cntrl:]]* ]]; then
                    bad=1
                fi
            elif (( have )); then
                multiline=1
            fi
        elif (( have )); then
            multiline=1
        fi
    done
    if (( have )) && (( ! multiline && ! bad )) && [[ -n $entry ]]; then
        printf '%s\n' "$entry"
    fi
    return 0
}

# Read normalized candidates on stdin and print the newest one that starts with
# <buffer> and differs from it. The buffer is quoted on the left, so glob and
# substitution characters match literally. No match: print nothing, return 1.
_bm_autocomplete_pick() {
    local buf=${1-} c best='' found=0
    if [[ -z $buf ]]; then
        return 1
    fi
    while IFS= read -r c || [[ -n $c ]]; do
        if [[ $c == "$buf"* && $c != "$buf" ]]; then
            best=$c
            found=1
        fi
    done
    if (( ! found )); then
        return 1
    fi
    printf '%s\n' "$best"
    return 0
}

# Current shell history candidates: clear HISTTIMEFORMAT in a subshell so
# `history` emits bare commands, cap the scan at 1000 entries to keep the
# startup-keypress cost bounded, discard stderr, then normalize.
_bm_autocomplete_candidates() {
    ( unset HISTTIMEFORMAT; history 1000 ) 2>/dev/null | _bm_autocomplete_parse
}

bm_autocomplete_startup() {
    if ! _bm_autocomplete_supported; then
        return 0
    fi
    if [[ $- != *i* ]]; then
        return 0
    fi
    bind -x '"\e[C": _bm_autocomplete_accept' 2>/dev/null || :
    bind -x '"\eOC": _bm_autocomplete_accept' 2>/dev/null || :
    bind -m vi-insert -x '"\e[C": _bm_autocomplete_accept' 2>/dev/null || :
    bind -m vi-insert -x '"\eOC": _bm_autocomplete_accept' 2>/dev/null || :
    if [[ ${AUTOCOMPLETE_GHOST:-0} == 1 ]]; then
        _bm_autocomplete_ghost_enable || :
    elif (( _BM_AG_ON )); then
        # Config was turned off while this shell still had the ghost bindings
        # (for example after another terminal ran `ghost off`). Re-sourcing
        # .bashrc must remove them instead of leaving a ghost that still paints.
        _bm_autocomplete_ghost_disable
    fi
    return 0
}

# bind -x entry point. Move the cursor right when it is not at the end; only
# complete at the end of a non-empty, single-line buffer. A multi-line buffer
# still moves the cursor right, but is never completed. History text is only
# ever assigned to READLINE_LINE as a string.
_bm_autocomplete_accept() {
    local line=${READLINE_LINE-} point=${READLINE_POINT-0} match=''

    if (( point < ${#line} )); then
        READLINE_POINT=$((point + 1))
        return 0
    fi
    if [[ $line == *$'\n'* ]]; then
        return 0
    fi
    if [[ -z $line ]]; then
        return 0
    fi

    match=$(_bm_autocomplete_candidates | _bm_autocomplete_pick "$line") || match=''
    if [[ -z $match ]]; then
        return 0
    fi

    # Append only the missing suffix. The typed prefix is left byte-for-byte
    # unchanged (Bash still redraws the line after any bind -x, but this keeps
    # the buffer change minimal and avoids re-quoting the prefix).
    line="${line}${match:${#line}}"
    READLINE_LINE=$line
    READLINE_POINT=${#line}
    return 0
}

# ===== Experimental inline ghost mode (opt-in) =====
# Readline has no hint buffer, so this paint-after-redraw approach needs a
# short-lived helper job per keystroke and can flicker or leave artifacts
# (especially on resize). It is disabled by default and only enabled with
# `bashmaster autocomplete ghost on` (AUTOCOMPLETE_GHOST=1).
_BM_AG_ON=${_BM_AG_ON:-0}
_BM_AG_GHOST=''

_bm_autocomplete_ghost_clear() {
    # Only clear when we actually painted something; otherwise Ctrl-U etc. at
    # a mid-line cursor would erase the user's own text to the right.
    if [[ -n $_BM_AG_GHOST ]]; then
        printf '\033[K' > /dev/tty 2>/dev/null || :
    fi
    _BM_AG_GHOST=''
}

_bm_autocomplete_ghost_paint() {
    local suffix=${1-}
    (( _BM_AG_ON )) || return 0
    [[ -n $suffix ]] || return 0
    _BM_AG_GHOST=$suffix
    # Launch the helper from a throwaway subshell: the parent shell then never
    # prints "[1] pid" and never keeps a job-table entry for it.
    ( {
        # readline redraws right after bind -x returns. A real short delay
        # (not `read < /dev/null`, which returns immediately on EOF) lets that
        # redraw finish before we paint, so the ghost survives at rest.
        sleep 0.01 2>/dev/null || :
        printf '\033[K\033[38;5;244m%s\033[0m\033[%dD' "$suffix" "${#suffix}" > /dev/tty
    } & ) 2>/dev/null || :
    return 0
}

_bm_autocomplete_ghost_update() {
    local line=${READLINE_LINE-} point=${READLINE_POINT-0} cand suffix
    (( _BM_AG_ON )) || return 0
    # Only suggest at end-of-line; if the cursor moved, drop tracking without
    # clearing (clearing there could delete the user's text).
    if (( point != ${#line} )); then
        _BM_AG_GHOST=''
        return 0
    fi
    _bm_autocomplete_ghost_clear
    [[ -n $line && $line != *$'\n'* ]] || return 0
    cand=$(_bm_autocomplete_candidates | _bm_autocomplete_pick "$line") || return 0
    [[ -n $cand ]] || return 0
    suffix=${cand:${#line}}
    [[ -n $suffix ]] || return 0
    _bm_autocomplete_ghost_paint "$suffix"
}

_bm_autocomplete_ghost_insert() {
    local char=${1-} line=${READLINE_LINE-} point=${READLINE_POINT-0}
    # At end-of-line the ghost sits to the right; clear it before redrawing.
    (( point == ${#line} )) && _bm_autocomplete_ghost_clear
    READLINE_LINE="${line:0:point}${char}${line:point}"
    READLINE_POINT=$((point + 1))
    _bm_autocomplete_ghost_update
}

_bm_autocomplete_ghost_accept() {
    local line=${READLINE_LINE-} point=${READLINE_POINT-0} suffix=$_BM_AG_GHOST
    if (( ! _BM_AG_ON )); then
        _bm_autocomplete_accept
        return 0
    fi
    if (( point < ${#line} )); then
        READLINE_POINT=$((point + 1))
        return 0
    fi
    _bm_autocomplete_ghost_clear
    if [[ -n $suffix ]]; then
        READLINE_LINE="${line}${suffix}"
        READLINE_POINT=${#READLINE_LINE}
    else
        _bm_autocomplete_accept
    fi
    return 0
}

_bm_autocomplete_ghost_backspace() {
    local line=${READLINE_LINE-} point=${READLINE_POINT-0}
    _bm_autocomplete_ghost_clear
    if (( point > 0 )); then
        READLINE_LINE="${line:0:point-1}${line:point}"
        READLINE_POINT=$((point - 1))
    fi
    _bm_autocomplete_ghost_update
}

_bm_autocomplete_ghost_kill_line() {
    _bm_autocomplete_ghost_clear
    READLINE_LINE=''
    READLINE_POINT=0
}

_bm_autocomplete_ghost_kill_word() {
    local line=${READLINE_LINE-} point=${READLINE_POINT-0} start=$point
    _bm_autocomplete_ghost_clear
    while (( start > 0 )) && [[ ${line:start-1:1} == ' ' ]]; do
        start=$((start - 1))
    done
    while (( start > 0 )) && [[ ${line:start-1:1} != ' ' ]]; do
        start=$((start - 1))
    done
    READLINE_LINE="${line:0:start}${line:point}"
    READLINE_POINT=$start
    _bm_autocomplete_ghost_update
}

_bm_autocomplete_ghost_enable() {
    _bm_autocomplete_supported || return 1
    [[ $- == *i* ]] || return 1
    (( _BM_AG_ON )) && return 0
    _BM_AG_ON=1
    local code oct char funcname
    for ((code=32; code<=126; code++)); do
        printf -v oct '%03o' "$code"
        printf -v char "\\$oct"
        funcname="_bm_ag_k${code}"
        eval "${funcname}() { _bm_autocomplete_ghost_insert $(printf '%q' "$char"); }"
        case $code in
            34) bind -x '"\"": _bm_ag_k34' ;;
            39) bind -x "\"'\": _bm_ag_k39" ;;
            92) bind -x '"\\\\": _bm_ag_k92' ;;
            *)  bind -x "\"${char}\": ${funcname}" ;;
        esac
    done
    bind -x '"\e[C": _bm_autocomplete_ghost_accept'
    bind -x '"\eOC": _bm_autocomplete_ghost_accept'
    bind -x '"\e[F": _bm_autocomplete_ghost_accept'
    bind -x '"\eOF": _bm_autocomplete_ghost_accept'
    # Linux console / rxvt send these sequences for End instead of \e[F.
    bind -x '"\e[4~": _bm_autocomplete_ghost_accept'
    bind -x '"\e[8~": _bm_autocomplete_ghost_accept'
    bind -x '"\C-?": _bm_autocomplete_ghost_backspace'
    bind -x '"\C-h": _bm_autocomplete_ghost_backspace'
    bind -x '"\C-u": _bm_autocomplete_ghost_kill_line'
    bind -x '"\C-w": _bm_autocomplete_ghost_kill_word'
    return 0
}

_bm_autocomplete_ghost_disable() {
    _bm_autocomplete_ghost_clear
    (( _BM_AG_ON )) || return 0
    _BM_AG_ON=0
    local code oct char
    for ((code=32; code<=126; code++)); do
        printf -v oct '%03o' "$code"
        printf -v char "\\$oct"
        case $code in
            34) bind '"\"": self-insert' ;;
            39) bind "\"'\": self-insert" ;;
            92) bind '"\\\\": self-insert' ;;
            *)  bind "\"${char}\": self-insert" ;;
        esac
        unset -f "_bm_ag_k${code}" 2>/dev/null || :
    done
    bind '"\e[C": forward-char'
    bind '"\eOC": forward-char'
    bind '"\e[F": end-of-line'
    bind '"\eOF": end-of-line'
    bind '"\e[4~": end-of-line'
    bind '"\e[8~": end-of-line'
    bind '"\C-?": backward-delete-char'
    bind '"\C-h": backward-delete-char'
    bind '"\C-u": unix-line-discard'
    bind '"\C-w": unix-word-rubout'
    # Restore the normal right-arrow history completion.
    bm_autocomplete_startup
    return 0
}

# CLI entry point: status | test <prefix> | off. The plugin is only dispatched
# by the core when enabled, so `enabled` reflects the current enabled list.
bm_autocomplete_cli() {
    local sub=${1:-} ver supported=no bound=no enabled=disabled blist ghost_state=''
    case $sub in
        ''|help|-h|--help)
            printf '%s\n' \
                "用法: bashmaster autocomplete <子命令>" \
                "  status        查看版本/绑定/启用/ghost 状态" \
                "  on            在当前 shell 启用（重新绑定右方向键）" \
                "  test <前缀>   预览将补全成的整行（可写多个词）" \
                "  off           当前 shell 恢复右箭头的普通移动" \
                "  ghost on|off  开关实验性行内灰色提示（默认关闭，emacs 模式）"
            return 0
            ;;
        status)
            ver="${BASH_VERSINFO[0]-0}.${BASH_VERSINFO[1]-0}"
            _bm_autocomplete_supported && supported=yes
            if [[ $- == *i* ]] && blist=$(bind -X 2>/dev/null) &&
                [[ $blist == *_bm_autocomplete_accept* ||
                   $blist == *_bm_autocomplete_ghost_accept* ]]; then
                bound=yes
            fi
            _bm_is_enabled autocomplete && enabled=enabled
            if (( _BM_AG_ON )); then
                ghost_state='on (active)'
            elif [[ ${AUTOCOMPLETE_GHOST:-0} == 1 ]]; then
                ghost_state='on (next interactive shell)'
            else
                ghost_state='off'
            fi
            printf 'supported: %s (Bash %s)\n' "$supported" "$ver"
            printf 'bound: %s\n' "$bound"
            printf 'enabled: %s\n' "$enabled"
            printf 'ghost: %s\n' "$ghost_state"
            printf 'hint: 光标在行尾时按右方向键补全；若刚启用，先执行 bashmaster autocomplete on\n'
            return 0
            ;;
        ghost)
            case ${2:-} in
                on)
                    bm_config_set AUTOCOMPLETE_GHOST 1 || return 1
                    if _bm_autocomplete_ghost_enable; then
                        printf 'autocomplete: 幽灵补全已开启（实验性）\n'
                    else
                        printf 'autocomplete: 已写入配置；当前 shell 非交互或版本不支持，下次交互式启动生效\n' >&2
                    fi
                    return 0
                    ;;
                off)
                    bm_config_set AUTOCOMPLETE_GHOST 0 || return 1
                    _bm_autocomplete_ghost_disable
                    printf 'autocomplete: 幽灵补全已关闭\n'
                    return 0
                    ;;
                ''|status)
                    if (( _BM_AG_ON )); then
                        printf 'ghost: on (active)\n'
                    elif [[ ${AUTOCOMPLETE_GHOST:-0} == 1 ]]; then
                        printf 'ghost: on (next interactive shell)\n'
                    else
                        printf 'ghost: off\n'
                    fi
                    return 0
                    ;;
                *)
                    printf 'autocomplete: usage: ghost on|off|status\n' >&2
                    return 1
                    ;;
            esac
            ;;
        test)
            # Use this shell's live history; command substitution keeps the
            # output textual — it is printed verbatim, never executed. Join
            # multiple words so `test git push` means the prefix "git push".
            local prefix='' match cand
            if (($# < 2)); then
                printf 'autocomplete: 用法: bashmaster autocomplete test <前缀>\n' >&2
                return 1
            fi
            prefix="${*:2}"
            if [[ -z $prefix ]]; then
                printf 'autocomplete: 前缀不能为空\n' >&2
                return 1
            fi
            if [[ $prefix == *$'\n'* || $prefix == *$'\r'* ]]; then
                printf 'autocomplete: 多行内容不支持补全\n' >&2
                return 1
            fi
            cand=$(_bm_autocomplete_candidates)
            if [[ -z $cand ]]; then
                printf 'autocomplete: 当前 shell 没有可用历史（history 需在交互式 shell 中）\n' >&2
                return 1
            fi
            match=$(printf '%s\n' "$cand" | _bm_autocomplete_pick "$prefix") || match=''
            if [[ -z $match ]]; then
                printf 'autocomplete: 没有以该前缀开头的历史命令（多行命令会被跳过）\n' >&2
                return 1
            fi
            printf '%s\n' "$match"
            return 0
            ;;
        on)
            if ! _bm_autocomplete_supported; then
                printf 'autocomplete: 需要 Bash 4.0+（当前 %s）\n' "${BASH_VERSINFO[0]-?}" >&2
                return 1
            fi
            if [[ $- != *i* ]]; then
                printf 'autocomplete: 只在交互式 shell 中可用\n' >&2
                return 1
            fi
            bm_autocomplete_startup
            blist=$(bind -X 2>/dev/null)
            if [[ $blist == *_bm_autocomplete_accept* ]]; then
                printf 'autocomplete: 已在当前 shell 启用（行尾按右方向键）\n'
                return 0
            fi
            printf 'autocomplete: 绑定失败，请检查终端/readline 设置\n' >&2
            return 1
            ;;
        off)
            # Restore the normal right-arrow movement for this shell only,
            # including vi-insert mode (startup binds it there too).
            bind '"\e[C": forward-char' 2>/dev/null || :
            bind '"\eOC": forward-char' 2>/dev/null || :
            bind -m vi-insert '"\e[C": forward-char' 2>/dev/null || :
            bind -m vi-insert '"\eOC": forward-char' 2>/dev/null || :
            return 0
            ;;
        *)
            printf 'usage: bashmaster autocomplete <status|test <prefix>|off>\n' >&2
            return 1
            ;;
    esac
}
