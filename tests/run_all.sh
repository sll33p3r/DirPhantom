#!/usr/bin/env bash
# ==============================================================================
# DirPhantom - Master Test Runner
# ==============================================================================

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

printf '==================================================================\n'
printf 'DirPhantom Test Suite\n'
printf '==================================================================\n'

# Syntax check all scripts first
printf '[Syntax] Checking all Bash scripts with bash -n...\n'
if ! bash -n "${ROOT_DIR}/dirphantom.sh" "${ROOT_DIR}/lib/"*.sh "${SCRIPT_DIR}/"*.sh; then
    printf '[FAIL] Syntax check failed\n' >&2
    exit 1
fi
printf '[PASS] Syntax check passed\n'

overall_rc=0
passed_suites=0
failed_suites=0

for test_script in \
    "${SCRIPT_DIR}/test_arguments.sh" \
    "${SCRIPT_DIR}/test_wordlist.sh" \
    "${SCRIPT_DIR}/test_http.sh" \
    "${SCRIPT_DIR}/test_reporter.sh" \
    "${SCRIPT_DIR}/test_hygiene.sh" \
    "${SCRIPT_DIR}/test_scanner.sh"
do
    suite_name="$(basename "$test_script")"
    printf '\n--- Running %s ---\n' "$suite_name"
    if bash "$test_script"; then
        printf '[PASS] %s\n' "$suite_name"
        passed_suites=$((passed_suites + 1))
    else
        printf '[FAIL] %s\n' "$suite_name" >&2
        failed_suites=$((failed_suites + 1))
        overall_rc=1
    fi
done

printf '\n==================================================================\n'
printf 'Suites Passed: %d | Suites Failed: %d\n' "$passed_suites" "$failed_suites"
if [[ "$overall_rc" -eq 0 ]]; then
    printf 'ALL TEST SUITES PASSED\n'
else
    printf 'SOME TESTS FAILED\n' >&2
fi
printf '==================================================================\n'
exit "$overall_rc"
