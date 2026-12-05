# Tests for plugins/autocomplete.sh pure matching logic.

test_supported_version() {
    assert_exit_code 1 -- _bm_autocomplete_supported 3
    assert_exit_code 0 -- _bm_autocomplete_supported 4
    assert_exit_code 0 -- _bm_autocomplete_supported 5
}

test_parse_normalizes_lines() {
    local out
    out=$(printf '    1  git status\n    2  git push origin main\n' | _bm_autocomplete_parse)
    assert_eq "$out" $'git status\ngit push origin main' \
        "parse strips the history line-number prefix and keeps oldest->newest order"

    out=$(printf '    4  123  looks numeric\n' | _bm_autocomplete_parse)
    assert_eq "$out" '123  looks numeric' \
        "parse keeps a command that itself begins with digits and spaces"

    out=$(printf '    3    two leading\n' | _bm_autocomplete_parse)
    assert_eq "$out" '  two leading' \
        "parse keeps real leading spaces in the command verbatim"
}

test_parse_drops_multiline_and_control() {
    local out
    out=$(printf '    1  for x in a; do\n\techo x\ndone\n    2  ls\n' |
        _bm_autocomplete_parse)
    assert_eq "$out" 'ls' \
        "parse drops a TAB-indented multi-line entry but keeps later ones"

    out=$(printf '    1  git commit \\\n-m x\n    2  ls\n' | _bm_autocomplete_parse)
    assert_eq "$out" 'ls' "parse drops a backslash-continued multi-line entry"

    out=$(printf '    1  echo a\rb\n    2  ok\n' | _bm_autocomplete_parse)
    assert_eq "$out" 'ok' "parse drops an entry containing a carriage return"

    out=$(printf '    1  echo \033x\n    2  ok\n' | _bm_autocomplete_parse)
    assert_eq "$out" 'ok' "parse drops an entry containing an escape character"

    out=$(printf '    1  echo a\001b\n    2  ok\n' | _bm_autocomplete_parse)
    assert_eq "$out" 'ok' "parse drops an entry containing another control character"
}

test_parse_drops_numbered_looking_continuation() {
    local out
    out=$(printf '    1  for x in a; do\n123  echo hi\ndone\n    2  ls\n' |
        _bm_autocomplete_parse)
    assert_eq "$out" 'ls' \
        "parse drops a multiline entry whose continuation looks like a numbered line"
}

test_pick_newest_prefix() {
    local out
    out=$(printf 'git status\ngit push origin main\n' | _bm_autocomplete_pick 'git pu')
    assert_eq "$out" 'git push origin main' "pick returns the prefix match"

    out=$(printf 'git push a\ngit push b\n' | _bm_autocomplete_pick 'git pu')
    assert_eq "$out" 'git push b' "pick returns the newest of several matches"
}

test_pick_skips_exact_match() {
    local out rc
    out=$(printf 'git push\ngit push origin main\n' | _bm_autocomplete_pick 'git push')
    assert_eq "$out" 'git push origin main' "pick skips the entry equal to the buffer"

    out=$(printf 'git status\n' | _bm_autocomplete_pick 'git status')
    rc=$?
    assert_eq "$rc" '1' "pick reports no match when only the exact entry exists"
    assert_eq "$out" '' "pick prints nothing when only the exact entry exists"
}

test_pick_empty_buffer() {
    local out rc
    out=$(printf 'git status\n' | _bm_autocomplete_pick ''); rc=$?
    assert_eq "$rc" '1' "pick rejects an empty buffer"
    assert_eq "$out" '' "pick prints nothing for an empty buffer"
}

test_pick_literal_specials() {
    local out rc pwn="$BM_TEST_TMP/pwn_autocomplete"
    out=$(printf 'echo $*[x]\necho $*[x]; touch %s\n' "$pwn" |
        _bm_autocomplete_pick 'echo $*[x]')
    rc=$?
    assert_eq "$rc" '0' "pick matches a buffer containing glob and substitution characters"
    assert_eq "$out" "echo \$*[x]; touch $pwn" \
        "pick returns the candidate literally, keeping special characters"
    assert_exit_code 1 -- test -e "$pwn"

    out=$(printf 'echo foo\n' | _bm_autocomplete_pick 'echo *')
    rc=$?
    assert_eq "$rc" '1' "pick treats wildcard characters in the buffer literally"
    assert_eq "$out" '' "pick prints nothing when a glob pattern does not match"

    local pwn2="$BM_TEST_TMP/pwn_backtick"
    out=$(printf 'echo `touch %s`\necho `touch %s` done\n' "$pwn2" "$pwn2" |
        _bm_autocomplete_pick "echo \`touch $pwn2\`")
    rc=$?
    assert_eq "$rc" '0' "pick matches a buffer containing backticks"
    assert_eq "$out" "echo \`touch $pwn2\` done" \
        "pick keeps backticks literal and never executes them"
    assert_exit_code 1 -- test -e "$pwn2"
}

test_parse_to_pick_end_to_end() {
    local out
    out=$(printf '    1  git status\n    2  git push origin main\n' |
        _bm_autocomplete_parse | _bm_autocomplete_pick 'git pu')
    assert_eq "$out" 'git push origin main' \
        "numbered history flows through parse into pick for buffer 'git pu'"

    out=$( ( history() { printf '    1  git status\n    2  git push origin main\n'; }
        _bm_autocomplete_candidates ) | _bm_autocomplete_pick 'git pu')
    assert_eq "$out" 'git push origin main' \
        "candidates output reaches pick with the real numbered history format"
}

test_accept_completes_at_end() {
    local out="$BM_TEST_TMP/accept_end.out" got READLINE_LINE READLINE_POINT
    history -c
    history -s 'git push origin main'
    READLINE_LINE='git pu'
    READLINE_POINT=6
    _bm_autocomplete_accept >"$out" 2>&1
    assert_eq "$READLINE_LINE" 'git push origin main' \
        "accept replaces the line with the newest prefix match"
    assert_eq "$READLINE_POINT" "${#READLINE_LINE}" \
        "accept puts the cursor at the end of the match"
    got=$(<"$out")
    assert_eq "$got" '' "accept writes nothing"
}

test_accept_moves_cursor_when_not_at_end() {
    local out="$BM_TEST_TMP/accept_mid.out" READLINE_LINE READLINE_POINT
    history -c
    history -s 'git push origin main'
    READLINE_LINE='git pu'
    READLINE_POINT=3
    _bm_autocomplete_accept >"$out" 2>&1
    assert_eq "$READLINE_LINE" 'git pu' \
        "accept leaves the line alone when the cursor is not at the end"
    assert_eq "$READLINE_POINT" '4' \
        "accept moves the cursor right by one when not at the end"
}

test_accept_empty_line() {
    local out="$BM_TEST_TMP/accept_empty.out" got READLINE_LINE READLINE_POINT
    history -c
    history -s 'git push origin main'
    READLINE_LINE=''
    READLINE_POINT=0
    _bm_autocomplete_accept >"$out" 2>&1
    assert_eq "$READLINE_LINE" '' "accept leaves an empty line empty"
    assert_eq "$READLINE_POINT" '0' "accept leaves the point at zero on an empty line"
    got=$(<"$out")
    assert_eq "$got" '' "accept writes nothing on an empty line"
}

test_accept_guards_multiline_and_no_match() {
    local out="$BM_TEST_TMP/accept_edge.out" READLINE_LINE READLINE_POINT
    history -c
    history -s 'git push origin main'

    # Multi-line buffer, cursor NOT at the end: still move right by one.
    READLINE_LINE=$'git pu\nmore'
    READLINE_POINT=6
    _bm_autocomplete_accept >"$out" 2>&1
    assert_eq "$READLINE_LINE" $'git pu\nmore' \
        "accept leaves a multi-line buffer alone when not at the end"
    assert_eq "$READLINE_POINT" '7' \
        "accept moves the point right by one on a multi-line buffer"

    # Multi-line buffer, cursor AT the end: never complete.
    READLINE_LINE=$'git pu\nmore'
    READLINE_POINT=11
    _bm_autocomplete_accept >"$out" 2>&1
    assert_eq "$READLINE_LINE" $'git pu\nmore' \
        "accept does not complete a multi-line buffer at the end"
    assert_eq "$READLINE_POINT" '11' \
        "accept does not move the point at the end of a multi-line buffer"

    READLINE_LINE='zzz'
    READLINE_POINT=3
    _bm_autocomplete_accept >"$out" 2>&1
    assert_eq "$READLINE_LINE" 'zzz' "accept leaves the line alone when nothing matches"
    assert_eq "$READLINE_POINT" '3' "accept leaves the point alone when nothing matches"
}

test_startup_noninteractive_silent() {
    local out rc
    out=$(bm_autocomplete_startup 2>&1)
    rc=$?
    assert_eq "$rc" '0' "startup returns 0 in a non-interactive shell"
    assert_eq "$out" '' "startup writes nothing in a non-interactive shell"
}

test_cli_status() {
    local out rc want_enabled
    out=$(bm_autocomplete_cli status); rc=$?
    assert_eq "$rc" '0' "status returns 0"
    assert_contains "$out" "supported: yes" "status reports support on Bash 4+"
    assert_contains "$out" "bound: no" "status reports not bound in a non-interactive shell"
    if _bm_is_enabled autocomplete; then want_enabled=enabled; else want_enabled=disabled; fi
    assert_contains "$out" "enabled: $want_enabled" "status reports the real enabled state"

    out=$(bm_autocomplete_cli bogus 2>/dev/null); rc=$?
    assert_eq "$rc" '1' "unknown subcommand returns 1"
}

test_accept_is_set_e_safe() {
    local out rc
    history -c
    history -s 'git push origin main'
    out=$( ( set -e
        READLINE_LINE='git pu'
        READLINE_POINT=6
        _bm_autocomplete_accept
        printf '%s' "$READLINE_LINE" ) ); rc=$?
    assert_eq "$rc" '0' "accept does not abort a set -e shell"
    assert_eq "$out" 'git push origin main' "accept completes under set -e"
}

test_cli_test_uses_history() {
    local out rc
    history -c
    history -s 'git push origin main'

    out=$(bm_autocomplete_cli test 'git pu'); rc=$?
    assert_eq "$rc" '0' "test returns 0 when the live history has a match"
    assert_eq "$out" 'git push origin main' \
        "test prints the full line it would complete to"

    out=$(bm_autocomplete_cli test git pu); rc=$?
    assert_eq "$rc" '0' "test joins multiple words into one prefix"
    assert_eq "$out" 'git push origin main' \
        "test accepts an unquoted multi-word prefix"

    out=$(bm_autocomplete_cli test 'zzz' 2>/dev/null); rc=$?
    assert_eq "$rc" '1' "test returns 1 when no history entry matches"
    assert_eq "$out" '' "test prints nothing on stdout when no history entry matches"
}

test_cli_test_explains_failures() {
    local out rc
    history -c
    history -s 'git push origin main'

    out=$(bm_autocomplete_cli test 2>&1); rc=$?
    assert_eq "$rc" '1' "test without a prefix fails"
    assert_contains "$out" "用法" "test without a prefix prints usage"

    out=$(bm_autocomplete_cli test '' 2>&1); rc=$?
    assert_eq "$rc" '1' "test with an empty prefix fails"
    assert_contains "$out" "前缀不能为空" "an empty prefix is explained"

    out=$(bm_autocomplete_cli test 'zzz' 2>&1); rc=$?
    assert_eq "$rc" '1' "a non-matching prefix fails"
    assert_contains "$out" "没有以该前缀开头" "a non-match is explained"

    out=$(bm_autocomplete_cli test $'a\nb' 2>&1); rc=$?
    assert_eq "$rc" '1' "a multi-line prefix fails"
    assert_contains "$out" "多行内容不支持补全" "a multi-line prefix is explained"
}

test_cli_on_noninteractive() {
    local out rc
    out=$(bm_autocomplete_cli on 2>&1); rc=$?
    assert_eq "$rc" '1' "on requires an interactive shell"
    assert_contains "$out" "只在交互式 shell 中可用" \
        "on explains the interactive requirement"
}

test_cli_ghost_status() {
    local out rc
    AUTOCOMPLETE_GHOST=0
    _BM_AG_ON=0
    out=$(bm_autocomplete_cli ghost status); rc=$?
    assert_eq "$rc" '0' "ghost status returns 0"
    assert_contains "$out" "ghost: off" "ghost is off by default"

    out=$(bm_autocomplete_cli ghost bogus 2>&1); rc=$?
    assert_eq "$rc" '1' "unknown ghost action fails"
    assert_contains "$out" "usage: ghost" "unknown ghost action prints usage"

    assert_exit_code 1 -- _bm_autocomplete_ghost_enable
}

test_cli_off_rebinds() {
    local outfile="$BM_TEST_TMP/cli_off.out" out rc bindings still vbinds vi_probe=no
    bind -x '"\e[C": _bm_autocomplete_accept' 2>/dev/null || :
    bind -x '"\eOC": _bm_autocomplete_accept' 2>/dev/null || :
    bindings=$(bind -X 2>/dev/null)
    assert_contains "$bindings" '_bm_autocomplete_accept' \
        "precondition: both arrow sequences are bound to accept"

    # vi-insert probing may be unavailable in some builds; skip that assertion
    # gracefully if so, but bind it as a precondition when it works.
    bind -m vi-insert -x '"\e[C": _bm_autocomplete_accept' 2>/dev/null || :
    bind -m vi-insert -x '"\eOC": _bm_autocomplete_accept' 2>/dev/null || :
    vbinds=$(bind -m vi-insert -X 2>/dev/null)
    [[ $vbinds == *_bm_autocomplete_accept* ]] && vi_probe=yes

    # Call directly (not via command substitution): `off` must change the
    # current shell's bindings, and a subshell would discard them.
    bm_autocomplete_cli off >"$outfile" 2>&1; rc=$?
    out=$(<"$outfile")
    assert_eq "$rc" '0' "off returns 0"
    assert_eq "$out" '' "off writes nothing"

    bindings=$(bind -X 2>/dev/null)
    still=no
    [[ $bindings == *_bm_autocomplete_accept* ]] && still=yes
    assert_eq "$still" 'no' "off restores forward-char on both emacs arrow sequences"

    if [[ $vi_probe == yes ]]; then
        vbinds=$(bind -m vi-insert -X 2>/dev/null)
        still=no
        [[ $vbinds == *_bm_autocomplete_accept* ]] && still=yes
        assert_eq "$still" 'no' "off restores forward-char on the vi-insert arrow sequences"
    fi
}

run_tests() {
    local before=$TEST_FAILURES
    printf '== test_autocomplete.sh ==\n'

    test_supported_version
    bm_report_test "test_supported_version" "$before"
    before=$TEST_FAILURES

    test_parse_normalizes_lines
    bm_report_test "test_parse_normalizes_lines" "$before"
    before=$TEST_FAILURES

    test_parse_drops_multiline_and_control
    bm_report_test "test_parse_drops_multiline_and_control" "$before"
    before=$TEST_FAILURES

    test_parse_drops_numbered_looking_continuation
    bm_report_test "test_parse_drops_numbered_looking_continuation" "$before"
    before=$TEST_FAILURES

    test_pick_newest_prefix
    bm_report_test "test_pick_newest_prefix" "$before"
    before=$TEST_FAILURES

    test_pick_skips_exact_match
    bm_report_test "test_pick_skips_exact_match" "$before"
    before=$TEST_FAILURES

    test_pick_empty_buffer
    bm_report_test "test_pick_empty_buffer" "$before"
    before=$TEST_FAILURES

    test_pick_literal_specials
    bm_report_test "test_pick_literal_specials" "$before"
    before=$TEST_FAILURES

    test_parse_to_pick_end_to_end
    bm_report_test "test_parse_to_pick_end_to_end" "$before"
    before=$TEST_FAILURES

    test_accept_completes_at_end
    bm_report_test "test_accept_completes_at_end" "$before"
    before=$TEST_FAILURES

    test_accept_moves_cursor_when_not_at_end
    bm_report_test "test_accept_moves_cursor_when_not_at_end" "$before"
    before=$TEST_FAILURES

    test_accept_empty_line
    bm_report_test "test_accept_empty_line" "$before"
    before=$TEST_FAILURES

    test_accept_guards_multiline_and_no_match
    bm_report_test "test_accept_guards_multiline_and_no_match" "$before"
    before=$TEST_FAILURES

    test_startup_noninteractive_silent
    bm_report_test "test_startup_noninteractive_silent" "$before"
    before=$TEST_FAILURES

    test_cli_status
    bm_report_test "test_cli_status" "$before"
    before=$TEST_FAILURES

    test_accept_is_set_e_safe
    bm_report_test "test_accept_is_set_e_safe" "$before"
    before=$TEST_FAILURES

    test_cli_test_uses_history
    bm_report_test "test_cli_test_uses_history" "$before"
    before=$TEST_FAILURES

    test_cli_test_explains_failures
    bm_report_test "test_cli_test_explains_failures" "$before"
    before=$TEST_FAILURES

    test_cli_on_noninteractive
    bm_report_test "test_cli_on_noninteractive" "$before"
    before=$TEST_FAILURES

    test_cli_ghost_status
    bm_report_test "test_cli_ghost_status" "$before"
    before=$TEST_FAILURES

    test_cli_off_rebinds
    bm_report_test "test_cli_off_rebinds" "$before"
}
