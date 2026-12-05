# Tests for lib/safe.sh

test_safe_rejects_symlink_escape() {
    local allowed="$BM_TEST_TMP/allowed"
    local outside="$BM_TEST_TMP/outside"
    mkdir -p "$allowed/plugins/user" "$outside"
    printf 'outside\n' > "$outside/target.sh"
    ln -s "$outside/target.sh" "$allowed/plugins/user/evil.sh"

    assert_exit_code 0 -- test -L "$allowed/plugins/user/evil.sh"
    assert_exit_code 1 -- bm_safe_file "$allowed" "$allowed/plugins/user/evil.sh"

    # Positive control: a regular file inside allowed is accepted.
    printf 'ok\n' > "$allowed/good.sh"
    assert_exit_code 0 -- bm_safe_file "$allowed" "$allowed/good.sh"

    # A symlinked parent that resolves outside allowed is also rejected.
    ln -s "$outside" "$allowed/linkdir"
    assert_exit_code 1 -- bm_safe_contains "$allowed" "$allowed/linkdir/good.sh"
}

test_safe_rejects_world_writable() {
    local f="$BM_TEST_TMP/world.sh"
    printf 'x\n' > "$f"
    chmod 600 "$f"
    assert_exit_code 0 -- bm_assert_private_file "$f"
    chmod 666 "$f"
    assert_exit_code 1 -- bm_assert_private_file "$f"
}

test_write_file_is_atomic() {
    local dest="$BM_TEST_TMP/data/atomic.conf"
    mkdir -p "$BM_TEST_TMP/data"
    printf 'payload\n' | bm_write_file "$dest"

    local actual
    actual=$(< "$dest")
    assert_eq "$actual" "payload" "bm_write_file writes stdin content"
    assert_exit_code 1 -- test -e "$dest.tmp.$$"
    assert_exit_code 0 -- bm_assert_private_file "$dest"
}

test_write_file_ignores_temp_symlink() {
    local dest="$BM_TEST_TMP/data/symlink.conf"
    local victim="$BM_TEST_TMP/data/victim"
    mkdir -p "$BM_TEST_TMP/data"
    printf 'SAFE\n' > "$victim"
    # The old implementation used ${dest}.tmp.$$ for a plain cat redirect.
    ln -s "$victim" "${dest}.tmp.$$"

    printf 'NEW\n' | bm_write_file "$dest"

    assert_eq "$(< "$victim")" "SAFE" "pre-created temp symlink is not followed"
    assert_eq "$(< "$dest")" "NEW" "destination receives the content"
    assert_true test ! -L "$dest" "destination is a regular file"
    assert_exit_code 0 -- bm_assert_private_file "$dest"

    # Remove the attacker's old-style link, then assert our own temp dirs are
    # cleaned up.
    rm -f -- "${dest}.tmp.$$"
    local f
    for f in "${dest}".tmp.*; do
        if [[ -e $f || -L $f ]]; then
            bm_assert_fail "temp dir cleanup" "$f"
        fi
    done
}

test_lock_acquire_success() {
    local lock="$BM_TEST_TMP/locks/own.lock"
    mkdir -p "$BM_TEST_TMP/locks"

    assert_exit_code 0 -- bm_lock_acquire "$lock"
    assert_exit_code 0 -- test -d "$lock.d"
    assert_eq "$(< "$lock.d/pid")" "$$" "lock pid is current shell"

    assert_exit_code 0 -- bm_lock_release "$lock"
    assert_exit_code 1 -- test -d "$lock.d"
}

test_lock_rejects_live_owner() {
    local lock="$BM_TEST_TMP/locks/live.lock"
    mkdir -p "$BM_TEST_TMP/locks"

    assert_exit_code 0 -- bm_lock_acquire "$lock"
    assert_exit_code 1 -- bm_lock_acquire "$lock"
    assert_eq "$(< "$lock.d/pid")" "$$" "live owner pid preserved"
    bm_lock_release "$lock"
}

bm_pid_alive_quiet() {
    kill -0 "$1" 2>/dev/null
}

test_lock_reclaims_dead_owner() {
    local lock="$BM_TEST_TMP/locks/dead.lock"
    mkdir -p "$BM_TEST_TMP/locks"

    ( : ) &
    local dead_pid=$!
    wait "$dead_pid" 2>/dev/null
    assert_exit_code 1 -- bm_pid_alive_quiet "$dead_pid"

    mkdir "$lock.d"
    printf '%s\n' "$dead_pid" > "$lock.d/pid"
    assert_exit_code 0 -- bm_lock_acquire "$lock"
    assert_eq "$(< "$lock.d/pid")" "$$" "reclaimed lock owned by current shell"
    bm_lock_release "$lock"
}

test_lock_release_only_own() {
    local lock="$BM_TEST_TMP/locks/other.lock"
    mkdir -p "$BM_TEST_TMP/locks" "$lock.d"
    printf '999999\n' > "$lock.d/pid"

    assert_exit_code 1 -- bm_lock_release "$lock"
    assert_exit_code 0 -- test -d "$lock.d"
    rm -rf -- "$lock.d"
}

run_tests() {
    local before=$TEST_FAILURES
    printf '== test_safe.sh ==\n'

    test_safe_rejects_symlink_escape
    bm_report_test "test_safe_rejects_symlink_escape" "$before"
    before=$TEST_FAILURES

    test_safe_rejects_world_writable
    bm_report_test "test_safe_rejects_world_writable" "$before"
    before=$TEST_FAILURES

    test_write_file_is_atomic
    bm_report_test "test_write_file_is_atomic" "$before"
    before=$TEST_FAILURES

    test_write_file_ignores_temp_symlink
    bm_report_test "test_write_file_ignores_temp_symlink" "$before"
    before=$TEST_FAILURES

    test_lock_acquire_success
    bm_report_test "test_lock_acquire_success" "$before"
    before=$TEST_FAILURES

    test_lock_rejects_live_owner
    bm_report_test "test_lock_rejects_live_owner" "$before"
    before=$TEST_FAILURES

    test_lock_reclaims_dead_owner
    bm_report_test "test_lock_reclaims_dead_owner" "$before"
    before=$TEST_FAILURES

    test_lock_release_only_own
    bm_report_test "test_lock_release_only_own" "$before"
}
