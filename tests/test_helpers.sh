#!/usr/bin/env bash
# ==============================================================================
# DirPhantom Test Suite - Shared Assertion Helpers
# ==============================================================================

TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

TEST_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

assert_eq() {
    local expected="$1"
    local actual="$2"
    local msg="${3:-values should be equal}"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [[ "$expected" == "$actual" ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        printf '  [FAIL] %s\n         Expected: %q\n         Actual  : %q\n' "$msg" "$expected" "$actual" >&2
    fi
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local msg="${3:-output should contain substring}"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [[ "$haystack" == *"$needle"* ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        printf '  [FAIL] %s\n         Missing substring: %q\n' "$msg" "$needle" >&2
    fi
}

assert_not_contains() {
    local haystack="$1"
    local needle="$2"
    local msg="${3:-output should not contain substring}"
    TESTS_RUN=$((TESTS_RUN + 1))
    if [[ "$haystack" != *"$needle"* ]]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        printf '  [FAIL] %s\n         Unexpected substring: %q\n' "$msg" "$needle" >&2
    fi
}

assert_ok() {
    local msg="$1"
    shift
    TESTS_RUN=$((TESTS_RUN + 1))
    if "$@" >/dev/null 2>&1; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        printf '  [FAIL] %s (command exited non-zero: %s)\n' "$msg" "$*" >&2
    fi
}

assert_fail() {
    local msg="$1"
    shift
    TESTS_RUN=$((TESTS_RUN + 1))
    if ! "$@" >/dev/null 2>&1; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        printf '  [FAIL] %s (expected command to fail, but it succeeded: %s)\n' "$msg" "$*" >&2
    fi
}

print_test_summary() {
    local suite="$1"
    printf '[%s] Run: %d | Passed: %d | Failed: %d\n' "$suite" "$TESTS_RUN" "$TESTS_PASSED" "$TESTS_FAILED"
    [[ "$TESTS_FAILED" -eq 0 ]]
}
