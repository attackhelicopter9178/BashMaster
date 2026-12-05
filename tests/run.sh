#!/usr/bin/env bash
# BashMaster test runner: source every tests/test_*.sh and call its run_tests.
set -u

_src=${BASH_SOURCE[0]}
if [[ $_src == */* ]]; then
    _src_dir=${_src%/*}
else
    _src_dir=.
fi
ROOT=$(cd -P -- "$_src_dir/.." && pwd -P)

source "$ROOT/tests/helpers.sh"
source "$ROOT/lib/safe.sh"
source "$ROOT/lib/config.sh"
source "$ROOT/lib/core.sh"
source "$ROOT/plugins/banner.sh"
source "$ROOT/plugins/quickcmd.sh"
source "$ROOT/plugins/autocomplete.sh"

TEST_FAILURES=0
bm_test_init || { printf 'bm_test_init failed\n'; exit 2; }

for test_file in "$ROOT"/tests/test_*.sh; do
    [[ -f $test_file ]] || continue
    source "$test_file" || { printf 'cannot source %s\n' "$test_file"; exit 2; }
    if declare -F run_tests >/dev/null; then
        run_tests
    else
        printf 'FAIL: %s does not define run_tests\n' "$test_file"
        TEST_FAILURES=$((TEST_FAILURES + 1))
    fi
done

bm_test_cleanup

if (( TEST_FAILURES == 0 )); then
    printf 'RESULT: PASS (0 failures)\n'
    exit 0
fi
printf 'RESULT: FAIL (%d failures)\n' "$TEST_FAILURES"
exit 1
