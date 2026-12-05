# Tests for plugins/quickcmd.sh

test_quickcmd_setup() {
    mkdir -p "$BM_TEST_TMP/config"
    printf 'BM_ENABLED_PLUGINS="banner quickcmd"\nBANNER_ART_FILE=\nQUICKCMD_STARTUP_SHOW=1\n' |
        bm_write_file "$BM_TEST_TMP/config/bm.conf"
    BM_BM_DIR="$BM_TEST_TMP"
    bm_config_register_keys BM_ENABLED_PLUGINS BANNER_ART_FILE QUICKCMD_STARTUP_SHOW
    bm_config_defaults
    bm_config_load "$BM_TEST_TMP/config/bm.conf"
    if declare -F bm_quickcmd_init >/dev/null; then
        bm_quickcmd_init
    fi
}

test_quickcmd_reset() {
    rm -f -- "$BM_TEST_TMP/config/quickcmd.tsv"
    rm -rf -- "$BM_TEST_TMP/config/quickcmd.tsv.lock.d"
}

test_quickcmd_add_and_render_with_comment() {
    local out
    test_quickcmd_reset

    assert_exit_code 0 -- bm_quickcmd_cli add 磁盘 -- 'df -h' --comment '查看磁盘占用'
    out=$(bm_quickcmd_render)
    assert_eq "$out" ' 1. 磁盘  df -h  # 查看磁盘占用' \
        "render shows label, command and optional comment"

    assert_exit_code 0 -- bm_quickcmd_cli add 内存 -- 'free -h'
    out=$(bm_quickcmd_render)
    assert_eq "$out" $' 1. 磁盘  df -h  # 查看磁盘占用\n 2. 内存  free -h' \
        "render omits # when the comment is empty"
}

test_quickcmd_fixed_slots() {
    local out i
    test_quickcmd_reset

    assert_exit_code 0 -- bm_quickcmd_cli add A -- 'echo A'
    assert_exit_code 0 -- bm_quickcmd_cli add B -- 'echo B'
    assert_exit_code 0 -- bm_quickcmd_cli add C -- 'echo C'
    assert_exit_code 0 -- bm_quickcmd_cli remove 2
    assert_exit_code 0 -- bm_quickcmd_cli add D -- 'echo D'
    assert_eq "$(bm_quickcmd_render)" $' 1. A  echo A\n 2. D  echo D\n 3. C  echo C' \
        "remove leaves a hole reused by the smallest free slot"

    for ((i=4; i<=10; i++)); do
        assert_exit_code 0 -- bm_quickcmd_cli add "S$i" -- "cmd$i"
    done
    assert_exit_code 1 -- bm_quickcmd_cli add OVERFLOW -- 'echo overflow' 2>/dev/null
    out=$(bm_quickcmd_render)
    assert_true test "${out#*OVERFLOW}" = "$out" "full slots reject new entries"
}

test_quickcmd_rejects_malformed_fields() {
    local pwn="$BM_TEST_TMP/pwn_malformed" out
    test_quickcmd_reset

    out=$(bm_quickcmd_cli add $'bad\nlabel' -- 'echo ok' 2>&1)
    assert_contains "$out" "不能包含制表符、换行或回车" \
        "a newline field is rejected with an explanation"

    assert_exit_code 1 -- bm_quickcmd_cli add $'bad\nlabel' -- 'echo ok' 2>/dev/null
    assert_exit_code 1 -- bm_quickcmd_cli add 'ok' -- $'echo\nok' 2>/dev/null
    assert_exit_code 1 -- bm_quickcmd_cli add 'ok' -- 'echo ok' --comment $'note\nnote' 2>/dev/null
    assert_exit_code 1 -- bm_quickcmd_cli add $'bad\tlabel' -- 'echo ok' 2>/dev/null
    assert_exit_code 1 -- bm_quickcmd_cli add 'ok' -- $'echo\tok' 2>/dev/null
    assert_exit_code 1 -- bm_quickcmd_cli add 'ok' -- 'echo ok' --comment $'note\tnote' 2>/dev/null
    assert_exit_code 1 -- bm_quickcmd_cli add 'ok' -- $'echo hi\n$(touch '"$pwn"')' 2>/dev/null

    assert_eq "$(bm_quickcmd_render)" "" "malformed entries are not stored"
    assert_exit_code 1 -- test -e "$pwn"
}

test_quickcmd_add_without_dashdash() {
    test_quickcmd_reset
    assert_exit_code 0 -- bm_quickcmd_cli add 简写 'echo short'
    assert_eq "$(bm_quickcmd_render)" ' 1. 简写  echo short' \
        "add accepts <label> <command> without the -- separator"

    assert_exit_code 0 -- bm_quickcmd_cli add 带注释 'echo note' --comment '说明'
    assert_eq "$(bm_quickcmd_render)" $' 1. 简写  echo short\n 2. 带注释  echo note  # 说明' \
        "add accepts --comment without the -- separator"
}

test_quickcmd_never_executes() {
    local pwn="$BM_TEST_TMP/pwn_render" out
    test_quickcmd_reset

    # quickcmd.tsv is user-managed: seed a literal $(touch ...) command directly
    # to prove that rendering displays text and never runs it.
    printf '1\t时间\t$(touch %s)\t%s\n' "$pwn" '只是展示' |
        bm_write_file "$BM_TEST_TMP/config/quickcmd.tsv"

    out=$(bm_quickcmd_render)
    assert_eq "$out" " 1. 时间  \$(touch $pwn)  # 只是展示" \
        "render prints the command and comment verbatim"
    assert_exit_code 1 -- test -e "$pwn"
}

test_quickcmd_edit_startup_and_show() {
    test_quickcmd_reset

    assert_exit_code 0 -- bm_quickcmd_cli add A -- 'echo A'
    assert_exit_code 0 -- bm_quickcmd_cli edit 1 --label B --comment '备注'
    assert_eq "$(bm_quickcmd_render)" ' 1. B  echo A  # 备注' \
        "edit updates only the given fields"

    assert_eq "$(bm_quickcmd_cli list)" "$(bm_quickcmd_render)" "list calls render"
    assert_eq "$(bm_quickcmd_cli show)" "$(bm_quickcmd_render)" "show calls render"

    assert_exit_code 0 -- bm_quickcmd_cli startup off
    assert_eq "$(bm_config_get QUICKCMD_STARTUP_SHOW)" "0" "startup off writes config"
    assert_eq "$(bm_quickcmd_startup)" "" "startup hook is silent when disabled"

    assert_exit_code 0 -- bm_quickcmd_cli startup on
    assert_eq "$(bm_config_get QUICKCMD_STARTUP_SHOW)" "1" "startup on writes config"
    assert_eq "$(bm_quickcmd_startup)" ' 1. B  echo A  # 备注' \
        "startup hook renders when enabled"
}

test_quickcmd_edit_rejects_empty_label_or_command() {
    local expected=' 1. A  echo A  # old'
    test_quickcmd_reset

    assert_exit_code 0 -- bm_quickcmd_cli add A -- 'echo A' --comment 'old'

    assert_exit_code 1 -- bm_quickcmd_cli edit 1 --label '' 2>/dev/null
    assert_eq "$(bm_quickcmd_render)" "$expected" \
        "empty label leaves the entry unchanged"

    assert_exit_code 1 -- bm_quickcmd_cli edit 1 --command '' 2>/dev/null
    assert_eq "$(bm_quickcmd_render)" "$expected" \
        "empty command leaves the entry unchanged"

    assert_exit_code 1 -- bm_quickcmd_cli edit 1 --label '' 2>/dev/null --command 'echo B'
    assert_eq "$(bm_quickcmd_render)" "$expected" \
        "a mixed edit with an empty label is rejected wholesale"
    assert_eq "$(< "$BM_TEST_TMP/config/quickcmd.tsv")" $'1\tA\techo A\told' \
        "rejected edits leave the TSV unchanged"

    # The comment is optional and may be cleared.
    assert_exit_code 0 -- bm_quickcmd_cli edit 1 --comment ''
    assert_eq "$(bm_quickcmd_render)" ' 1. A  echo A' \
        "an empty comment is allowed and clears the comment"
}

test_quickcmd_rejects_carriage_return() {
    test_quickcmd_reset

    assert_exit_code 1 -- bm_quickcmd_cli add $'bad\rlabel' -- 'echo ok' 2>/dev/null
    assert_exit_code 1 -- bm_quickcmd_cli add 'ok' -- $'echo\rok' 2>/dev/null
    assert_exit_code 1 -- bm_quickcmd_cli add 'ok' -- 'echo ok' --comment $'note\rnate' 2>/dev/null
    assert_eq "$(bm_quickcmd_render)" "" "carriage-return fields are not stored"
}

test_quickcmd_menu_and_run() {
    local out
    test_quickcmd_reset
    assert_exit_code 0 -- bm_quickcmd_cli add A -- 'printf RAN'

    out=$(bm_quickcmd_cli run 1 2>/dev/null)
    assert_eq "$out" "RAN" "run executes the stored command"
    assert_exit_code 1 -- bm_quickcmd_cli run 2 2>/dev/null
    assert_exit_code 1 -- bm_quickcmd_cli run 99 2>/dev/null

    out=$(printf '' | bm_quickcmd_cli menu 2>&1)
    assert_contains "$out" "0. 退出" "menu lists the exit option"
    assert_contains "$out" "1. A" "menu lists entries"
}

test_quickcmd_empty_hint() {
    test_quickcmd_reset
    local out
    out=$(bm_quickcmd_cli show 2>&1)
    assert_contains "$out" "还没有快捷命令" "show explains the empty state"
    out=$(bm_quickcmd_cli list 2>&1)
    assert_contains "$out" "quickcmd" "list explains the empty state"
    out=$(bm_quickcmd_cli menu 2>&1)
    assert_contains "$out" "还没有快捷命令" "menu explains the empty state"
    assert_eq "$(bm_quickcmd_render)" "" "render itself stays silent when empty"
    assert_exit_code 0 -- bm_quickcmd_cli help >/dev/null
}

run_tests() {
    local before=$TEST_FAILURES
    printf '== test_quickcmd.sh ==\n'

    test_quickcmd_setup

    test_quickcmd_add_and_render_with_comment
    bm_report_test "test_quickcmd_add_and_render_with_comment" "$before"
    before=$TEST_FAILURES

    test_quickcmd_fixed_slots
    bm_report_test "test_quickcmd_fixed_slots" "$before"
    before=$TEST_FAILURES

    test_quickcmd_rejects_malformed_fields
    bm_report_test "test_quickcmd_rejects_malformed_fields" "$before"
    before=$TEST_FAILURES

    test_quickcmd_add_without_dashdash
    bm_report_test "test_quickcmd_add_without_dashdash" "$before"
    before=$TEST_FAILURES

    test_quickcmd_never_executes
    bm_report_test "test_quickcmd_never_executes" "$before"
    before=$TEST_FAILURES

    test_quickcmd_edit_startup_and_show
    bm_report_test "test_quickcmd_edit_startup_and_show" "$before"
    before=$TEST_FAILURES

    test_quickcmd_edit_rejects_empty_label_or_command
    bm_report_test "test_quickcmd_edit_rejects_empty_label_or_command" "$before"
    before=$TEST_FAILURES

    test_quickcmd_rejects_carriage_return
    bm_report_test "test_quickcmd_rejects_carriage_return" "$before"
    before=$TEST_FAILURES

    test_quickcmd_menu_and_run
    bm_report_test "test_quickcmd_menu_and_run" "$before"
    before=$TEST_FAILURES

    test_quickcmd_empty_hint
    bm_report_test "test_quickcmd_empty_hint" "$before"
}
