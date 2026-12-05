# Tests for install.sh / uninstall.sh.
# Every path lives under BM_TEST_TMP; the real ~/.bashrc is never touched.

BM_INSTALL_ROOT="$BM_TEST_TMP/install"
BM_INSTALL_HOME="$BM_INSTALL_ROOT/home"
BM_INSTALL_DIR="$BM_INSTALL_ROOT/dir"
BM_INSTALL_BASHRC="$BM_INSTALL_HOME/.bashrc"
BM_INSTALL_MARKER='# bashmaster'

_bm_install_reset() {
    rm -rf -- "$BM_INSTALL_ROOT"
    mkdir -p -- "$BM_INSTALL_HOME"
    : > "$BM_INSTALL_BASHRC"
}

_bm_install_run() {
    HOME="$BM_INSTALL_HOME" bash "$ROOT/install.sh" "$@" > "$BM_INSTALL_ROOT/io.log" 2>&1
}

_bm_uninstall_run() {
    HOME="$BM_INSTALL_HOME" bash "$ROOT/uninstall.sh" "$@" > "$BM_INSTALL_ROOT/io.log" 2>&1
}

_bm_install_run_in() {
    local cwd=$1; shift
    ( cd "$cwd" && HOME="$BM_INSTALL_HOME" bash "$ROOT/install.sh" "$@" > "$BM_INSTALL_ROOT/io.log" 2>&1 )
}

_bm_uninstall_run_in() {
    local cwd=$1; shift
    ( cd "$cwd" && HOME="$BM_INSTALL_HOME" bash "$ROOT/uninstall.sh" "$@" > "$BM_INSTALL_ROOT/io.log" 2>&1 )
}

_bm_phys_dir() {
    ( cd -P -- "$1" 2>/dev/null && pwd -P )
}

_bm_install_marker_count() {
    local f=$1 line n=0
    [[ -f $f ]] || { printf '0'; return 0; }
    while IFS= read -r line || [[ -n $line ]]; do
        [[ $line == *"$BM_INSTALL_MARKER"* ]] && n=$((n + 1))
    done < "$f"
    printf '%s' "$n"
}

_bm_install_temp_count() {
    local dir=${1:-$BM_INSTALL_HOME} f n=0
    for f in "$dir"/.bashrc.bm.*; do
        [[ -e $f || -L $f ]] && n=$((n + 1))
    done
    printf '%s' "$n"
}

_bm_install_mode() {
    stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1" 2>/dev/null
}

test_install_single_bashrc_line() {
    _bm_install_reset
    assert_exit_code 0 -- _bm_install_run --dir "$BM_INSTALL_DIR"
    assert_exit_code 0 -- _bm_install_run --dir "$BM_INSTALL_DIR"

    assert_eq "$(_bm_install_marker_count "$BM_INSTALL_BASHRC")" "1" \
        "two installs leave exactly one marked bashrc line"
    assert_eq "$(< "$BM_INSTALL_BASHRC")" \
        ". \"$BM_INSTALL_DIR/bashmaster.sh\" # bashmaster" \
        "bashrc contains the exact source line"
    assert_true test -f "$BM_INSTALL_DIR/bashmaster.sh" "bashmaster.sh is installed"
    assert_true test -d "$BM_INSTALL_DIR/lib" "lib/ is installed"
    assert_true test -d "$BM_INSTALL_DIR/plugins" "plugins/ is installed"
    assert_true test -f "$BM_INSTALL_DIR/config/bm.conf" "config/bm.conf is installed"
    assert_eq "$(< "$BM_INSTALL_DIR/config/bm.conf")" \
        $'BM_ENABLED_PLUGINS="banner quickcmd autocomplete"\nBANNER_ART_FILE=""\nQUICKCMD_STARTUP_SHOW=0' \
        "initial config uses the required default keys"
}

test_install_idempotent() {
    _bm_install_reset
    assert_exit_code 0 -- _bm_install_run --dir "$BM_INSTALL_DIR"

    printf 'BM_PLUGIN_NAME="keep"\n' > "$BM_INSTALL_DIR/plugins/user/keep.sh"
    printf 'BM_ENABLED_PLUGINS="banner"\nBANNER_ART_FILE=""\nQUICKCMD_STARTUP_SHOW=0\n' \
        > "$BM_INSTALL_DIR/config/bm.conf"

    assert_exit_code 0 -- _bm_install_run --dir "$BM_INSTALL_DIR"

    assert_eq "$(< "$BM_INSTALL_DIR/plugins/user/keep.sh")" 'BM_PLUGIN_NAME="keep"' \
        "existing user plugin survives reinstall"
    assert_eq "$(< "$BM_INSTALL_DIR/config/bm.conf")" \
        $'BM_ENABLED_PLUGINS="banner"\nBANNER_ART_FILE=""\nQUICKCMD_STARTUP_SHOW=0' \
        "existing config is not overwritten"
    assert_true test -d "$BM_INSTALL_DIR/config/art" "config/art/ exists"
    assert_true test ! -e "$BM_INSTALL_DIR/cache" "unused cache/ is not created"
    assert_eq "$(_bm_install_marker_count "$BM_INSTALL_BASHRC")" "1" \
        "reinstall keeps a single marked line"
}

test_uninstall_no_residue() {
    _bm_install_reset
    printf '# keep me\n' > "$BM_INSTALL_BASHRC"
    assert_exit_code 0 -- _bm_install_run --dir "$BM_INSTALL_DIR"

    printf 'state\n' > "$BM_INSTALL_DIR/config/art/state.txt"
    printf 'art\n' > "$BM_INSTALL_DIR/config/art/mine.txt"
    printf 'BM_PLUGIN_NAME="mine"\n' > "$BM_INSTALL_DIR/plugins/user/mine.sh"

    assert_exit_code 0 -- _bm_uninstall_run --dir "$BM_INSTALL_DIR"

    assert_eq "$(_bm_install_marker_count "$BM_INSTALL_BASHRC")" "0" \
        "uninstall removes all marked lines"
    assert_eq "$(< "$BM_INSTALL_BASHRC")" "# keep me" \
        "uninstall preserves unmarked bashrc content"
    assert_true test ! -e "$BM_INSTALL_DIR" "install directory is removed"
    assert_eq "$(_bm_install_temp_count "$BM_INSTALL_HOME")" "0" \
        "no .bashrc.bm.* temp files remain"
}

test_install_rejects_foreign_dir() {
    _bm_install_reset
    mkdir -p -- "$BM_INSTALL_DIR"
    printf 'precious\n' > "$BM_INSTALL_DIR/keep.txt"

    assert_exit_code 1 -- _bm_install_run --dir "$BM_INSTALL_DIR"
    assert_eq "$(< "$BM_INSTALL_DIR/keep.txt")" "precious" \
        "foreign target data is left untouched"
    assert_eq "$(_bm_install_marker_count "$BM_INSTALL_BASHRC")" "0" \
        "rejected install does not touch bashrc"
    assert_true test ! -e "$BM_INSTALL_DIR/bashmaster.sh" \
        "rejected install copies no files"
}

test_uninstall_rejects_non_bm_dir() {
    _bm_install_reset
    mkdir -p -- "$BM_INSTALL_DIR"
    printf 'precious\n' > "$BM_INSTALL_DIR/keep.txt"
    printf '. "%s/bashmaster.sh" # bashmaster\n' "$BM_INSTALL_DIR" > "$BM_INSTALL_BASHRC"

    assert_exit_code 1 -- _bm_uninstall_run --dir "$BM_INSTALL_DIR" --yes
    assert_true test -d "$BM_INSTALL_DIR" "non-BashMaster directory is not removed"
    assert_eq "$(< "$BM_INSTALL_DIR/keep.txt")" "precious" "foreign data is left untouched"
    assert_eq "$(_bm_install_marker_count "$BM_INSTALL_BASHRC")" "1" \
        "rejected uninstall leaves .bashrc untouched"
}

test_bashrc_symlink_preserved() {
    _bm_install_reset
    local target="$BM_INSTALL_HOME/dotfiles/bashrc" line
    mkdir -p -- "$BM_INSTALL_HOME/dotfiles"
    printf '# user rc\n' > "$target"
    chmod 640 "$target"
    rm -f -- "$BM_INSTALL_BASHRC"
    ln -s dotfiles/bashrc "$BM_INSTALL_BASHRC"
    line=". \"$BM_INSTALL_DIR/bashmaster.sh\" # bashmaster"

    assert_exit_code 0 -- _bm_install_run --dir "$BM_INSTALL_DIR"
    assert_true test -L "$BM_INSTALL_BASHRC" "install keeps .bashrc a symlink"
    assert_eq "$(readlink "$BM_INSTALL_BASHRC")" "dotfiles/bashrc" "install keeps the link target"
    assert_eq "$(< "$target")" $'# user rc\n'"$line" \
        "install writes the source line into the resolved file"
    assert_eq "$(_bm_install_mode "$target")" "640" "install preserves resolved file mode"
    assert_eq "$(_bm_install_temp_count "$BM_INSTALL_HOME/dotfiles")" "0" \
        "no temp files beside the resolved target after install"

    assert_exit_code 0 -- _bm_uninstall_run --dir "$BM_INSTALL_DIR"
    assert_true test -L "$BM_INSTALL_BASHRC" "uninstall keeps .bashrc a symlink"
    assert_eq "$(readlink "$BM_INSTALL_BASHRC")" "dotfiles/bashrc" "uninstall keeps the link target"
    assert_eq "$(< "$target")" "# user rc" "uninstall removes only the source line"
    assert_eq "$(_bm_install_mode "$target")" "640" "uninstall preserves resolved file mode"
    assert_eq "$(_bm_install_temp_count "$BM_INSTALL_HOME/dotfiles")" "0" \
        "no temp files beside the resolved target after uninstall"
}

test_install_preserves_bashrc_content_and_dedups() {
    _bm_install_reset
    local line=". \"$BM_INSTALL_DIR/bashmaster.sh\" # bashmaster"
    printf '# user rc\nexport FOO=1\n' > "$BM_INSTALL_BASHRC"
    printf '. "/stale/one/bashmaster.sh" # bashmaster\n. "/stale/two/bashmaster.sh" # bashmaster\n' \
        >> "$BM_INSTALL_BASHRC"
    chmod 640 "$BM_INSTALL_BASHRC"

    assert_exit_code 0 -- _bm_install_run --dir "$BM_INSTALL_DIR"
    assert_eq "$(< "$BM_INSTALL_BASHRC")" $'# user rc\nexport FOO=1\n'"$line" \
        "existing content is kept and stale markers collapse to one line"
    assert_eq "$(_bm_install_marker_count "$BM_INSTALL_BASHRC")" "1" \
        "exactly one marker line remains"
    assert_eq "$(_bm_install_mode "$BM_INSTALL_BASHRC")" "640" \
        "regular .bashrc mode is preserved"
}

test_readonly_bashrc_roundtrip() {
    _bm_install_reset
    local line=". \"$BM_INSTALL_DIR/bashmaster.sh\" # bashmaster"
    printf '# user rc\n' > "$BM_INSTALL_BASHRC"
    chmod 400 "$BM_INSTALL_BASHRC"

    assert_exit_code 0 -- _bm_install_run --dir "$BM_INSTALL_DIR"
    assert_eq "$(< "$BM_INSTALL_BASHRC")" $'# user rc\n'"$line" \
        "install succeeds with an owner-read-only .bashrc"
    assert_eq "$(_bm_install_mode "$BM_INSTALL_BASHRC")" "400" \
        "install restores mode 0400"

    assert_exit_code 0 -- _bm_uninstall_run --dir "$BM_INSTALL_DIR"
    assert_eq "$(< "$BM_INSTALL_BASHRC")" "# user rc" \
        "uninstall succeeds with an owner-read-only .bashrc"
    assert_eq "$(_bm_install_mode "$BM_INSTALL_BASHRC")" "400" \
        "uninstall restores mode 0400"
}

test_install_relative_dir_bashrc_is_absolute() {
    _bm_install_reset
    local work="$BM_INSTALL_ROOT/work" rel='myplugins/bashmaster' expected out
    mkdir -p -- "$work"
    expected="$(_bm_phys_dir "$work")/$rel/bashmaster.sh"

    assert_exit_code 0 -- _bm_install_run_in "$work" --dir "$rel"
    assert_eq "$(< "$BM_INSTALL_BASHRC")" ". \"$expected\" # bashmaster" \
        "relative --dir is written as an absolute path in .bashrc"
    assert_true test -f "$expected" "install tree lives at the resolved relative path"

    out=$(cd "$BM_INSTALL_HOME" && HOME="$BM_INSTALL_HOME" bash --norc -i -c \
        '. "$HOME/.bashrc" >/dev/null 2>&1; bashmaster version' 2>/dev/null)
    assert_eq "$out" "0.1.5" "CLI works after sourcing .bashrc from another CWD"
}

test_uninstall_relative_dir_rejects_mismatch() {
    _bm_install_reset
    local work="$BM_INSTALL_ROOT/work" other="$BM_INSTALL_ROOT/other"
    local rel='myplugins/bashmaster' abs marker_before
    mkdir -p -- "$work" "$other"
    abs="$(_bm_phys_dir "$work")/$rel"

    assert_exit_code 0 -- _bm_install_run_in "$work" --dir "$rel"
    marker_before=$(< "$BM_INSTALL_BASHRC")

    assert_exit_code 1 -- _bm_uninstall_run_in "$other" --dir "$rel" --yes
    assert_eq "$(< "$BM_INSTALL_BASHRC")" "$marker_before" \
        "mismatched uninstall leaves .bashrc untouched"
    assert_true test -f "$abs/bashmaster.sh" "mismatched uninstall leaves install tree intact"
    assert_contains "$(< "$BM_INSTALL_ROOT/io.log")" "refusing to clean" \
        "mismatch is reported as an error"

    # The canonical path uninstalls cleanly from an unrelated CWD (zero residue).
    assert_exit_code 0 -- _bm_uninstall_run_in "$other" --dir "$abs"
    assert_eq "$(_bm_install_marker_count "$BM_INSTALL_BASHRC")" "0" \
        "correct uninstall removes the marker"
    assert_true test ! -e "$abs" "correct uninstall leaves no install tree"
}

test_install_via_direct_execution() {
    _bm_install_reset
    assert_exit_code 0 -- bash -c "cd '$ROOT' && HOME='$BM_INSTALL_HOME' ./install.sh --dir '$BM_INSTALL_DIR' > '$BM_INSTALL_ROOT/io.log' 2>&1"
    assert_true test -f "$BM_INSTALL_DIR/bashmaster.sh" "direct execution installs the entry point"
    assert_eq "$(_bm_install_marker_count "$BM_INSTALL_BASHRC")" "1" "direct execution writes exactly one marker line"
}

test_uninstall_rejects_dir_without_entry_point() {
    _bm_install_reset
    local d="$BM_INSTALL_ROOT/fake"
    mkdir -p "$d/config"
    printf 'BM_ENABLED_PLUGINS="banner quickcmd"\n' > "$d/config/bm.conf"
    printf '. "%s/bashmaster.sh" %s\n' "$d" "$BM_INSTALL_MARKER" > "$BM_INSTALL_BASHRC"

    assert_exit_code 1 -- _bm_uninstall_run --dir "$d" --yes
    assert_true test -d "$d" "directory without the entry point is preserved"
    assert_contains "$(< "$BM_INSTALL_BASHRC")" "$BM_INSTALL_MARKER" "marker line is preserved"
}

test_scripts_are_executable() {
    local f
    for f in "$ROOT/install.sh" "$ROOT/uninstall.sh" "$ROOT/bashmaster.sh"; do
        assert_true test -x "$f" "$f is executable"
    done
}

run_tests() {
    local before=$TEST_FAILURES
    printf '== test_install.sh ==\n'

    test_install_single_bashrc_line
    bm_report_test "test_install_single_bashrc_line" "$before"
    before=$TEST_FAILURES

    test_install_idempotent
    bm_report_test "test_install_idempotent" "$before"
    before=$TEST_FAILURES

    test_uninstall_no_residue
    bm_report_test "test_uninstall_no_residue" "$before"
    before=$TEST_FAILURES

    test_install_rejects_foreign_dir
    bm_report_test "test_install_rejects_foreign_dir" "$before"
    before=$TEST_FAILURES

    test_uninstall_rejects_non_bm_dir
    bm_report_test "test_uninstall_rejects_non_bm_dir" "$before"
    before=$TEST_FAILURES

    test_bashrc_symlink_preserved
    bm_report_test "test_bashrc_symlink_preserved" "$before"
    before=$TEST_FAILURES

    test_install_preserves_bashrc_content_and_dedups
    bm_report_test "test_install_preserves_bashrc_content_and_dedups" "$before"
    before=$TEST_FAILURES

    test_readonly_bashrc_roundtrip
    bm_report_test "test_readonly_bashrc_roundtrip" "$before"
    before=$TEST_FAILURES

    test_install_relative_dir_bashrc_is_absolute
    bm_report_test "test_install_relative_dir_bashrc_is_absolute" "$before"
    before=$TEST_FAILURES

    test_uninstall_relative_dir_rejects_mismatch
    bm_report_test "test_uninstall_relative_dir_rejects_mismatch" "$before"
    before=$TEST_FAILURES

    test_scripts_are_executable
    bm_report_test "test_scripts_are_executable" "$before"
    before=$TEST_FAILURES

    test_uninstall_rejects_dir_without_entry_point
    bm_report_test "test_uninstall_rejects_dir_without_entry_point" "$before"
    before=$TEST_FAILURES

    test_install_via_direct_execution
    bm_report_test "test_install_via_direct_execution" "$before"
}
