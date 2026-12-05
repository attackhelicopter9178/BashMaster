# Pure-Bash test harness for BashMaster. Bash 3.2 compatible.

BM_TEST_TMP=""
TEST_FAILURES=0

bm_test_init() {
    BM_TEST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/bashmaster-test.XXXXXX") || return 1
    export BM_TEST_TMP
}

bm_test_cleanup() {
    if [[ -n "$BM_TEST_TMP" && -d "$BM_TEST_TMP" ]]; then
        rm -rf -- "$BM_TEST_TMP"
    fi
}

bm_assert_fail() {
    local msg=$1 detail=$2
    printf 'FAIL: %s%s\n' "$msg" "${detail:+ ($detail)}"
    TEST_FAILURES=$((TEST_FAILURES + 1))
}

bm_report_test() {
    local name=$1 before=$2
    if (( TEST_FAILURES == before )); then
        printf '  PASS %s\n' "$name"
    else
        printf '  FAIL %s\n' "$name"
    fi
}

assert_eq() {
    local actual=$1 expected=$2 msg=$3
    if [[ "$actual" != "$expected" ]]; then
        bm_assert_fail "$msg" "expected <$expected>, got <$actual>"
    fi
}

assert_contains() {
    local haystack=$1 needle=$2 msg=$3
    if [[ "$haystack" != *"$needle"* ]]; then
        bm_assert_fail "$msg" "needle <$needle> not found in <$haystack>"
    fi
}

# assert_true <condition-command> [args...] <msg>
# Runs the command formed by all arguments except the last (the message).
assert_true() {
    local msg=${@: -1}
    local -a cmd
    cmd=( "${@:1:$#-1}" )
    if (( ${#cmd[@]} == 0 )); then
        bm_assert_fail "$msg" "no condition given"
        return
    fi
    if ! "${cmd[@]}"; then
        bm_assert_fail "$msg" "condition failed: ${cmd[*]}"
    fi
}

assert_exit_code() {
    local expected=$1
    shift
    if [[ ${1:-} == "--" ]]; then
        shift
    fi
    "$@"
    local actual=$?
    if [[ "$actual" != "$expected" ]]; then
        bm_assert_fail "$*" "expected exit $expected, got $actual"
    fi
}
