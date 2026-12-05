# Tests for lib/core.sh and the dual-mode bashmaster.sh entry point.

# Build a self-contained throwaway install tree so bashmaster.sh resolves its
# own directory from BASH_SOURCE and loads the same libs the runner uses.
test_core_setup() {
    mkdir -p "$BM_TEST_TMP/lib" "$BM_TEST_TMP/plugins/user" "$BM_TEST_TMP/config"
    cp "$ROOT/bashmaster.sh" "$BM_TEST_TMP/bashmaster.sh"
    cp "$ROOT"/lib/*.sh "$BM_TEST_TMP/lib/"
    printf 'BM_ENABLED_PLUGINS="banner quickcmd"\nBANNER_ART_FILE=\nQUICKCMD_STARTUP_SHOW=1\n' |
        bm_write_file "$BM_TEST_TMP/config/bm.conf"

    # Sourcing in this (non-interactive) runner sets BM_VERSION then returns
    # before any lib is loaded — the single source of truth for the version.
    BM_VERSION_TEST=""
    if [[ -f $ROOT/bashmaster.sh ]]; then
        source "$ROOT/bashmaster.sh"
        BM_VERSION_TEST=${BM_VERSION:-}
    fi
    BM_BM_DIR="$BM_TEST_TMP"
}

test_non_interactive_silent() {
    local out
    out=$(bash -c '. "$BM_TEST_TMP/bashmaster.sh"' 2>&1)
    assert_eq "$out" "" "sourcing from a non-interactive shell is silent"
}

test_disable_silent() {
    local out
    # The brief's guard case: non-interactive source must be silent and must
    # not leave the dispatch function behind.
    out=$(BASHMASTER_DISABLE=1 bash -c '. "$BM_TEST_TMP/bashmaster.sh"; declare -F bm_cli_dispatch >/dev/null && printf DEFINED' 2>&1)
    assert_eq "$out" "" "BASHMASTER_DISABLE source is silent with no dispatch function"

    # Stronger case: force an interactive shell so the non-interactive guard
    # does not mask the disable guard. --norc keeps .bashrc out of the way.
    # Job-control warnings are stderr noise in a non-tty; suppress them so the
    # silence assertion checks only our own output.
    out=$(BASHMASTER_DISABLE=1 bash --norc -i -c '. "$BM_TEST_TMP/bashmaster.sh"; declare -F bm_cli_dispatch >/dev/null && printf DEFINED' 2>/dev/null)
    assert_eq "$out" "" "BASHMASTER_DISABLE stops an interactive startup"
}

test_cli_help_and_version() {
    local out
    assert_true test -n "$BM_VERSION_TEST" "BM_VERSION is defined by bashmaster.sh"
    out=$(bash "$BM_TEST_TMP/bashmaster.sh" version 2>&1)
    assert_contains "$out" "$BM_VERSION_TEST" "version prints BM_VERSION"

    out=$(bash "$BM_TEST_TMP/bashmaster.sh" help 2>&1)
    assert_contains "$out" "list" "help mentions list"
    assert_contains "$out" "config" "help mentions config"
}

test_cli_no_args_shows_help() {
    local out rc=0
    out=$(bm_cli_dispatch 2>&1) || rc=$?
    assert_eq "$rc" "0" "bare bashmaster returns 0"
    assert_contains "$out" "用法" "bare bashmaster prints usage"
    assert_contains "$out" "quickcmd" "help lists the quickcmd plugin"
    assert_contains "$out" "autocomplete" "help lists the autocomplete plugin"

    rc=0
    out=$(bash "$BM_TEST_TMP/bashmaster.sh" 2>&1) || rc=$?
    assert_eq "$rc" "0" "direct execution with no command returns 0"
    assert_contains "$out" "用法" "direct execution with no command prints usage"
}

test_plugin_name_validation() {
    assert_exit_code 0 -- bm_plugin_is_valid_name "good_1"
    assert_exit_code 1 -- bm_plugin_is_valid_name "bad-name"
    assert_exit_code 1 -- bm_plugin_is_valid_name "Bad"
    assert_exit_code 1 -- bm_plugin_is_valid_name "1bad"
    assert_exit_code 1 -- bm_plugin_is_valid_name ""
}

test_plugin_load_and_dispatch() {
    local plugin="$BM_TEST_TMP/plugins/greeter.sh" out
    printf '%s\n' \
        'BM_PLUGIN_NAME="greeter"' \
        'bm_greeter_init() { BM_GREETER_INIT=1; }' \
        'bm_greeter_startup() { printf "GREETER_STARTUP\\n"; }' \
        'bm_greeter_cli() { printf "GREETER_CLI:%s\\n" "$1"; }' |
        bm_write_file "$plugin"

    BM_ENABLED_PLUGINS="greeter"
    BM_GREETER_INIT=""
    assert_exit_code 0 -- bm_plugin_load greeter
    assert_exit_code 0 -- bm_plugin_init_all
    assert_eq "$BM_GREETER_INIT" "1" "init hook ran for enabled plugin"
    _bm_test_has_greeter_cli() { declare -F bm_greeter_cli >/dev/null; }
    assert_true _bm_test_has_greeter_cli "plugin cli function is defined"
    assert_contains "$(bm_cli_dispatch greeter hello)" "GREETER_CLI:hello" "plugin subcommand is forwarded"
    assert_contains "$(bm_cli_dispatch version)" "$BM_VERSION_TEST" "core version command works"

    # Direct execution must load plugins too, but not run startup hooks.
    printf 'BM_ENABLED_PLUGINS="greeter"\nBANNER_ART_FILE=\nQUICKCMD_STARTUP_SHOW=1\n' |
        bm_write_file "$BM_TEST_TMP/config/bm.conf"
    out=$(bash "$BM_TEST_TMP/bashmaster.sh" greeter direct 2>&1)
    assert_eq "$out" "GREETER_CLI:direct" "direct CLI forwards to plugin without startup output"

    assert_exit_code 1 -- bm_plugin_load "bad-name"
    assert_exit_code 1 -- bm_plugin_load "../evil"
    printf '%s\n' 'BM_PLUGIN_NAME="other"' | bm_write_file "$BM_TEST_TMP/plugins/wrong.sh"
    assert_exit_code 1 -- bm_plugin_load wrong
}

test_cli_recreates_missing_config() {
    local conf="$BM_TEST_TMP/config/bm.conf" out rc=0
    mkdir -p -- "$BM_TEST_TMP/plugins"
    printf 'BM_PLUGIN_NAME="banner"\n' |
        bm_write_file "$BM_TEST_TMP/plugins/banner.sh"
    printf 'BM_ENABLED_PLUGINS="banner"\nBANNER_ART_FILE=""\nQUICKCMD_STARTUP_SHOW=1\n' |
        bm_write_file "$conf"
    rm -f -- "$conf"

    out=$(bash "$BM_TEST_TMP/bashmaster.sh" enable banner 2>&1) || rc=$?
    assert_eq "$rc" "0" "enable succeeds after config deletion"
    assert_eq "$out" "" "rebuilt config produces no diagnostic noise"
    assert_true test -f "$conf" "missing config is recreated"
    assert_contains "$(< "$conf")" 'BM_ENABLED_PLUGINS="banner quickcmd autocomplete"' \
        "rebuilt config uses defaults"
    assert_contains "$(< "$conf")" 'QUICKCMD_STARTUP_SHOW="0"' \
        "rebuilt config contains all registered keys"
}

test_cli_enable_rejects_missing_plugin() {
    local conf="$BM_TEST_TMP/config/bm.conf" out rc=0 before
    printf 'BM_ENABLED_PLUGINS="banner"\nBANNER_ART_FILE=""\nQUICKCMD_STARTUP_SHOW=1\n' |
        bm_write_file "$conf"
    before=$(< "$conf")

    out=$(bash "$BM_TEST_TMP/bashmaster.sh" enable nosuchplugin 2>&1) || rc=$?
    assert_eq "$rc" "1" "enabling a missing plugin fails"
    assert_contains "$out" "plugin not found" "missing plugin is reported"
    assert_eq "$(< "$conf")" "$before" "missing plugin leaves config unchanged"
}

test_sourced_lib_failure_reports_diagnostic() {
    local dir="$BM_TEST_TMP/nolib" out
    mkdir -p -- "$dir"
    cp "$ROOT/bashmaster.sh" "$dir/bashmaster.sh"

    out=$(bash --norc -i -c '. "$1/bashmaster.sh"' _ "$dir" 2>&1 >/dev/null)
    assert_contains "$out" "cannot load lib/safe.sh" \
        "sourced lib load failure prints a diagnostic"
}

test_plugin_init_reloads_keys_from_config() {
    local cfg="$BM_TEST_TMP/config/bm.conf" plug="$BM_TEST_TMP/plugins/user/extra.sh" out
    printf 'BM_ENABLED_PLUGINS="extra"\nEXTRA_KEY="hello"\n' | bm_write_file "$cfg"
    printf '%s\n' \
        'BM_PLUGIN_NAME="extra"' \
        'bm_extra_init() { bm_config_register_keys EXTRA_KEY; }' \
        'bm_extra_cli() { bm_config_get EXTRA_KEY; }' | bm_write_file "$plug"

    out=$(bash "$BM_TEST_TMP/bashmaster.sh" extra show 2>&1)
    assert_eq "$out" "hello" "plugin key takes effect after its init registers it"
}

test_shortcut_name_conflict() {
    local out bindir
    # An existing shell function must survive; a warning names the shortcut.
    out=$(bash --norc -i -c '
        bm() { printf USER_BM; }
        bmq() { printf USER_BMQ; }
        . "$BM_TEST_TMP/bashmaster.sh" >/dev/null
        printf "BM=%s BMQ=%s BASHMASTER=%s\n" "$(bm)" "$(bmq)" "$(type -t bashmaster)"
    ' 2>&1)
    assert_contains "$out" "BM=USER_BM BMQ=USER_BMQ BASHMASTER=function" \
        "existing functions are kept while other shortcuts still work"
    assert_contains "$out" "跳过短命令 bm" "conflicting bm is reported"
    assert_contains "$out" "跳过短命令 bmq" "conflicting bmq is reported"

    # The same guard applies to a PATH command of the same name.
    bindir="$BM_TEST_TMP/bin"
    mkdir -p "$bindir"
    printf '#!/bin/sh\nprintf USER_BM_PATH\n' > "$bindir/bm"
    chmod +x "$bindir/bm"
    out=$(PATH="$bindir:$PATH" bash --norc -i -c '
        . "$BM_TEST_TMP/bashmaster.sh" >/dev/null
        printf "BM=%s\n" "$(bm)"
    ' 2>&1)
    assert_contains "$out" "BM=USER_BM_PATH" "existing PATH command is kept"
    assert_contains "$out" "跳过短命令 bm" "conflicting PATH command is reported"
}

test_shortcut_resource_is_quiet() {
    local out
    out=$(bash --norc -i -c '
        . "$BM_TEST_TMP/bashmaster.sh" >/dev/null
        . "$BM_TEST_TMP/bashmaster.sh" >/dev/null
    ' 2>&1)
    case $out in
        *跳过短命令*) bm_assert_fail "re-sourcing warns about owned shortcuts" "$out" ;;
    esac
}

run_tests() {
    local before=$TEST_FAILURES
    printf '== test_core.sh ==\n'

    test_core_setup

    test_non_interactive_silent
    bm_report_test "test_non_interactive_silent" "$before"
    before=$TEST_FAILURES

    test_disable_silent
    bm_report_test "test_disable_silent" "$before"
    before=$TEST_FAILURES

    test_cli_help_and_version
    bm_report_test "test_cli_help_and_version" "$before"
    before=$TEST_FAILURES

    test_cli_no_args_shows_help
    bm_report_test "test_cli_no_args_shows_help" "$before"
    before=$TEST_FAILURES

    test_plugin_name_validation
    bm_report_test "test_plugin_name_validation" "$before"
    before=$TEST_FAILURES

    test_plugin_load_and_dispatch
    bm_report_test "test_plugin_load_and_dispatch" "$before"
    before=$TEST_FAILURES

    test_cli_recreates_missing_config
    bm_report_test "test_cli_recreates_missing_config" "$before"
    before=$TEST_FAILURES

    test_cli_enable_rejects_missing_plugin
    bm_report_test "test_cli_enable_rejects_missing_plugin" "$before"
    before=$TEST_FAILURES

    test_sourced_lib_failure_reports_diagnostic
    bm_report_test "test_sourced_lib_failure_reports_diagnostic" "$before"
    before=$TEST_FAILURES

    test_plugin_init_reloads_keys_from_config
    bm_report_test "test_plugin_init_reloads_keys_from_config" "$before"
    before=$TEST_FAILURES

    test_shortcut_name_conflict
    bm_report_test "test_shortcut_name_conflict" "$before"
    before=$TEST_FAILURES

    test_shortcut_resource_is_quiet
    bm_report_test "test_shortcut_resource_is_quiet" "$before"
}
