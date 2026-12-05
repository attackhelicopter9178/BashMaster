# Tests for lib/config.sh

test_config_load_safe() {
    bm_config_register_keys BM_ENABLED_PLUGINS BANNER_ART_FILE QUICKCMD_STARTUP_SHOW AUTOCOMPLETE_GHOST
    bm_config_defaults

    assert_eq "$(bm_config_get BM_ENABLED_PLUGINS)" "banner quickcmd autocomplete" "defaults enable banner quickcmd autocomplete"
    assert_eq "$(bm_config_get BANNER_ART_FILE)" "" "defaults leave art file empty"
    assert_eq "$(bm_config_get QUICKCMD_STARTUP_SHOW)" "0" "defaults keep quickcmd quiet at startup"
    assert_eq "$(bm_config_get AUTOCOMPLETE_GHOST)" "0" "defaults keep ghost off"

    assert_exit_code 0 -- bm_config_is_allowed BANNER_ART_FILE
    assert_exit_code 1 -- bm_config_is_allowed EVIL_KEY

    local f="$BM_TEST_TMP/safe.conf"
    printf '# comment\n\nBANNER_ART_FILE="a b"\nEVIL_KEY="x"\n' | bm_write_file "$f"
    assert_exit_code 0 -- bm_config_load "$f"

    assert_eq "$(bm_config_get BANNER_ART_FILE)" "a b" "quoted value with space is loaded"
    assert_exit_code 1 -- test -n "${EVIL_KEY+x}"
}

test_config_rejects_injection() {
    bm_config_register_keys BM_ENABLED_PLUGINS BANNER_ART_FILE QUICKCMD_STARTUP_SHOW
    bm_config_defaults

    local f="$BM_TEST_TMP/inject.conf" pwn="$BM_TEST_TMP/pwn"
    printf "BM_ENABLED_PLUGINS='\$(touch %s)'\n" "$pwn" | bm_write_file "$f"
    assert_exit_code 0 -- bm_config_load "$f"

    assert_exit_code 1 -- test -e "$pwn"
    assert_eq "$(bm_config_get BM_ENABLED_PLUGINS)" "\$(touch $pwn)" "payload is kept as literal text"
}

# A double-quoted payload executes under source/eval but stays literal with
# printf -v; the brief's single-quoted fixture alone cannot distinguish them.
test_config_rejects_double_quote_injection() {
    bm_config_register_keys BM_ENABLED_PLUGINS BANNER_ART_FILE QUICKCMD_STARTUP_SHOW
    bm_config_defaults

    local f="$BM_TEST_TMP/inject_double.conf" pwn="$BM_TEST_TMP/pwn_double"
    printf 'BM_ENABLED_PLUGINS="$(touch %s)"\n' "$pwn" | bm_write_file "$f"
    assert_exit_code 0 -- bm_config_load "$f"

    assert_exit_code 1 -- test -e "$pwn"
    assert_eq "$(bm_config_get BM_ENABLED_PLUGINS)" "\$(touch $pwn)" "double-quoted payload is kept as literal text"
}

test_config_set_roundtrip() {
    bm_config_register_keys BM_ENABLED_PLUGINS BANNER_ART_FILE QUICKCMD_STARTUP_SHOW
    bm_config_defaults

    local f="$BM_TEST_TMP/roundtrip.conf"
    printf 'QUICKCMD_STARTUP_SHOW=1\n' | bm_write_file "$f"
    assert_exit_code 0 -- bm_config_load "$f"

    assert_exit_code 0 -- bm_config_set QUICKCMD_STARTUP_SHOW 0
    assert_eq "$(bm_config_get QUICKCMD_STARTUP_SHOW)" "0" "set updates the in-memory value"
    assert_exit_code 0 -- bm_assert_private_file "$f"
    assert_contains "$(< "$f")" 'QUICKCMD_STARTUP_SHOW="0"' "file is rewritten with KEY=\"value\""

    assert_exit_code 0 -- bm_config_load "$f"
    assert_eq "$(bm_config_get QUICKCMD_STARTUP_SHOW)" "0" "value survives a reload"

    assert_exit_code 1 -- bm_config_set QUICKCMD_STARTUP_SHOW $'0\n1'
}

test_config_load_rejects_symlink() {
    local real="$BM_TEST_TMP/real.conf" link="$BM_TEST_TMP/link.conf"
    bm_config_register_keys BANNER_ART_FILE
    bm_config_defaults
    printf 'BANNER_ART_FILE="from-real"\n' | bm_write_file "$real"
    ln -s "$real" "$link"

    assert_exit_code 1 -- bm_config_load "$link"
    assert_eq "$(bm_config_get BANNER_ART_FILE)" "" "symlinked config is not loaded"
}

test_config_set_preserves_unregistered_keys() {
    local f="$BM_TEST_TMP/keep.conf"
    bm_config_register_keys BM_ENABLED_PLUGINS BANNER_ART_FILE QUICKCMD_STARTUP_SHOW
    bm_config_defaults
    printf 'BM_ENABLED_PLUGINS="banner quickcmd"\nQUICKCMD_STARTUP_SHOW=1\nEXTRA_KEY="hello"\n' > "$f"
    assert_exit_code 0 -- bm_config_load "$f"

    assert_exit_code 0 -- bm_config_set QUICKCMD_STARTUP_SHOW 0
    assert_contains "$(< "$f")" 'EXTRA_KEY="hello"' "unregistered key survives an unrelated set"
}

run_tests() {
    local before=$TEST_FAILURES
    printf '== test_config.sh ==\n'

    test_config_load_safe
    bm_report_test "test_config_load_safe" "$before"
    before=$TEST_FAILURES

    test_config_rejects_injection
    bm_report_test "test_config_rejects_injection" "$before"
    before=$TEST_FAILURES

    test_config_rejects_double_quote_injection
    bm_report_test "test_config_rejects_double_quote_injection" "$before"
    before=$TEST_FAILURES

    test_config_set_roundtrip
    bm_report_test "test_config_set_roundtrip" "$before"
    before=$TEST_FAILURES

    test_config_load_rejects_symlink
    bm_report_test "test_config_load_rejects_symlink" "$before"
    before=$TEST_FAILURES

    test_config_set_preserves_unregistered_keys
    bm_report_test "test_config_set_preserves_unregistered_keys" "$before"
}
