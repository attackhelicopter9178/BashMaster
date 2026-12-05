# Tests for plugins/banner.sh

test_banner_setup() {
    mkdir -p "$BM_TEST_TMP/config/art"
    printf 'BM_ENABLED_PLUGINS="banner"\nBANNER_ART_FILE=\nQUICKCMD_STARTUP_SHOW=1\n' |
        bm_write_file "$BM_TEST_TMP/config/bm.conf"
    BM_BM_DIR="$BM_TEST_TMP"
    BANNER_ART_FILE=""
    PS1=''
    if declare -F bm_banner_init >/dev/null; then
        bm_banner_init
    fi
    bm_config_load "$BM_TEST_TMP/config/bm.conf"
}

test_banner_default_render() {
    local out plain art first
    local expected
    expected=$(cat <<'ART'
 ___               _                           _
| _ )  __ _   ___ | |_    __  __   __ _   ___ | |_   ___   _ _
| _ \ / _` | (_-< | ' \  |  \/  | / _` | (_-< |  _| / -_) | '_|
|___/ \__,_| /__/ |_||_| |_|  |_| \__,_| /__/  \__| \__|  |_|
ART
)

    out=$(bm_banner_render)
    plain=$(printf '%s\n' "$out" | sed $'s/\033\\[[0-9;]*m//g')
    first=${plain%%$'\n'*}
    art=${plain#*$'\n'}
    assert_contains "$first" '$ ' "render starts with a prompt-looking line"
    while IFS= read -r line; do
        assert_contains "$art" "$line" "mixed-case art line is rendered: $line"
    done <<< "$expected"
    assert_contains "$out" $'\033[' "default render uses ANSI escape sequences"
    assert_true test "${art#*BashMaster}" = "$art" \
        "the art itself has no small BashMaster label"
}

test_banner_set_art() {
    local src="$BM_TEST_TMP/my art!.txt" val
    printf 'CUSTOM ART\n' | bm_write_file "$src"

    assert_exit_code 0 -- bm_banner_cli set-art "$src"
    val=$(bm_config_get BANNER_ART_FILE)
    assert_contains "$val" "config/art/" "set-art stores a config/art/ path"
    assert_true test -f "$BM_BM_DIR/$val" "set-art writes the file under BM_BM_DIR"
    assert_eq "$(< "$BM_BM_DIR/$val")" "CUSTOM ART" "set-art copies the art content"
    assert_contains "$(bm_banner_render)" "CUSTOM ART" "render prefers the configured art file"
}

test_banner_set_art_accepts_external_file() {
    local outside_dir="$BM_TEST_TMP/../bashmaster-outside-$$" after before
    mkdir -p "$outside_dir"
    printf 'EXTERNAL ART\n' | bm_write_file "$outside_dir/art.txt"

    before=$(bm_config_get BANNER_ART_FILE)
    assert_exit_code 0 -- bm_banner_cli set-art "$outside_dir/art.txt"
    after=$(bm_config_get BANNER_ART_FILE)
    assert_contains "$after" "config/art/" "external art is stored under config/art/"
    assert_eq "$(< "$BM_BM_DIR/$after")" "EXTERNAL ART" "external art content is copied"
    assert_contains "$(bm_banner_render)" "EXTERNAL ART" "external art is rendered"
    assert_true test "$after" != "$before" "external art updates the config"

    rm -rf -- "$outside_dir"
}

test_banner_set_art_rejects_world_writable() {
    local src="$BM_TEST_TMP/world.txt" before after
    printf 'SHOULD NOT BE USED\n' > "$src"
    chmod 666 "$src"
    before=$(bm_config_get BANNER_ART_FILE)

    assert_exit_code 1 -- bm_banner_cli set-art "$src"
    after=$(bm_config_get BANNER_ART_FILE)
    assert_eq "$after" "$before" "world-writable art leaves config unchanged"
    assert_true test ! -e "$BM_BM_DIR/config/art/world.txt" \
        "world-writable art is not copied"
}

test_banner_set_art_rejects_symlink() {
    local real="$BM_TEST_TMP/secret.txt" link="$BM_TEST_TMP/link.txt" before after
    printf 'secret\n' | bm_write_file "$real"
    ln -s "$real" "$link"
    before=$(bm_config_get BANNER_ART_FILE)

    assert_exit_code 1 -- bm_banner_cli set-art "$link"
    after=$(bm_config_get BANNER_ART_FILE)
    assert_eq "$after" "$before" "symlinked art leaves config unchanged"
    assert_true test ! -e "$BM_BM_DIR/config/art/link.txt" "symlinked art is not copied"
}

test_banner_set_art_rejects_missing() {
    local src="$BM_TEST_TMP/does-not-exist.txt" before after
    before=$(bm_config_get BANNER_ART_FILE)

    assert_exit_code 1 -- bm_banner_cli set-art "$src"
    after=$(bm_config_get BANNER_ART_FILE)
    assert_eq "$after" "$before" "missing art leaves config unchanged"
    assert_true test ! -e "$BM_BM_DIR/config/art/does-not-exist.txt" \
        "missing art is not copied"
}

run_tests() {
    local before=$TEST_FAILURES
    printf '== test_banner.sh ==\n'

    test_banner_setup

    test_banner_default_render
    bm_report_test "test_banner_default_render" "$before"
    before=$TEST_FAILURES

    test_banner_set_art
    bm_report_test "test_banner_set_art" "$before"
    before=$TEST_FAILURES

    test_banner_set_art_accepts_external_file
    bm_report_test "test_banner_set_art_accepts_external_file" "$before"
    before=$TEST_FAILURES

    test_banner_set_art_rejects_world_writable
    bm_report_test "test_banner_set_art_rejects_world_writable" "$before"
    before=$TEST_FAILURES

    test_banner_set_art_rejects_symlink
    bm_report_test "test_banner_set_art_rejects_symlink" "$before"
    before=$TEST_FAILURES

    test_banner_set_art_rejects_missing
    bm_report_test "test_banner_set_art_rejects_missing" "$before"
}
