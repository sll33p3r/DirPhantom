#!/usr/bin/env bash
# ==============================================================================
# DirPhantom Tests - Arguments & URL Validation
# ==============================================================================

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR/..
# shellcheck source=tests/test_helpers.sh
source "${SCRIPT_DIR}/test_helpers.sh"
# shellcheck source=lib/colors.sh
source "${TEST_ROOT}/lib/colors.sh"
# shellcheck source=lib/wordlist.sh
source "${TEST_ROOT}/lib/wordlist.sh"
# shellcheck source=lib/arguments.sh
source "${TEST_ROOT}/lib/arguments.sh"

NO_COLOR=1
init_colors

TMP_WL="$(mktemp)"
printf 'admin\nindex\n' > "$TMP_WL"
trap 'rm -f "$TMP_WL"' EXIT

# Valid URLs
assert_ok "Valid http URL" validate_url "http://example.com"
assert_ok "Valid https URL with port and path" validate_url "https://sub.example.com:8443/app"
assert_ok "Valid IPv4 URL" validate_url "http://127.0.0.1:8080"
assert_ok "Valid IPv6 URL" validate_url "http://[::1]:8080/test"

# Invalid URLs
assert_fail "Empty URL rejected" validate_url ""
assert_fail "Missing scheme rejected" validate_url "example.com"
assert_fail "FTP scheme rejected" validate_url "ftp://example.com"
assert_fail "Invalid port > 65535 rejected" validate_url "http://example.com:70000"
assert_fail "Invalid port 0 rejected" validate_url "http://example.com:0"

# Argument parsing - full flags
assert_ok "Parse full CLI arguments" parse_arguments \
    -u "https://example.com/" -w "$TMP_WL" -t 15 -e ".php, html,txt" \
    -o "/tmp/out.json" -x "404,500" -mc "200,301" \
    --timeout 8 --connect-timeout 3 -r --depth 3 --delay 0.25 \
    --user-agent "TestUA/1.0" -v

assert_ok "Validate full CLI arguments" validate_arguments
assert_eq "https://example.com" "$TARGET_URL" "Trailing slash normalized"
assert_eq "15" "$THREADS" "Threads parsed"
assert_eq "php,html,txt" "$EXTENSIONS" "Extensions normalized"
assert_eq "json" "$OUTPUT_FORMAT" "Output format inferred as json"
assert_eq "404,500" "$EXCLUDE_CODES" "Exclude codes parsed"
assert_eq "200,301" "$MATCH_CODES" "Match codes parsed"
assert_eq "8" "$TIMEOUT" "Timeout parsed"
assert_eq "3" "$CONNECT_TIMEOUT" "Connect timeout parsed"
assert_eq "1" "$RECURSIVE" "Recursive flag set"
assert_eq "3" "$MAX_DEPTH" "Depth parsed"
assert_eq "0.25" "$DELAY" "Delay parsed"
assert_eq "TestUA/1.0" "$USER_AGENT" "User-Agent parsed"
assert_eq "1" "$VERBOSE" "Verbose flag set"

# Long --flag=value syntax
assert_ok "Parse equals syntax" parse_arguments \
    --url=http://127.0.0.1:8080 --wordlist="$TMP_WL" --match-codes=200,403 --format=csv
assert_ok "Validate equals syntax" validate_arguments
assert_eq "200,403" "$MATCH_CODES" "Match codes equals syntax"
assert_eq "csv" "$OUTPUT_FORMAT" "Explicit format csv"

# Help and version flags
assert_ok "Parse --help" parse_arguments --help
assert_eq "help" "$ACTION_EXIT" "Help action set"
assert_ok "Parse --version" parse_arguments --version
assert_eq "version" "$ACTION_EXIT" "Version action set"

# Failure cases
assert_fail "No arguments fails" parse_arguments
assert_fail "Unknown flag fails" parse_arguments --unknown-flag
assert_fail "Missing value for -u fails" parse_arguments -u
parse_arguments -u "http://example.com" -w "/nonexistent/wordlist.txt" >/dev/null 2>&1
assert_fail "Missing wordlist fails validation" validate_arguments

parse_arguments -u "http://example.com" -w "$TMP_WL" -t 0 >/dev/null 2>&1
assert_fail "Zero threads fails validation" validate_arguments

parse_arguments -u "http://example.com" -w "$TMP_WL" --timeout 0 >/dev/null 2>&1
assert_fail "Zero timeout fails validation" validate_arguments

parse_arguments -u "http://example.com" -w "$TMP_WL" --timeout abc >/dev/null 2>&1
assert_fail "Non-numeric timeout fails validation" validate_arguments

parse_arguments -u "http://example.com" -w "$TMP_WL" -mc "200,abc" >/dev/null 2>&1
assert_fail "Invalid status code list fails validation" validate_arguments

parse_arguments -u "http://example.com" -w "$TMP_WL" --delay -1 >/dev/null 2>&1
assert_fail "Negative delay fails validation" validate_arguments

# Leading-zero integers must be parsed as base-10 (no bash octal error on 08/09)
assert_ok "Parse leading-zero threads and depth (08)" parse_arguments -u "http://example.com" -w "$TMP_WL" -t 08 --depth 08
assert_ok "Validate leading-zero threads and depth (08)" validate_arguments
assert_eq "8" "$THREADS" "Leading-zero threads normalized to 8"
assert_eq "8" "$MAX_DEPTH" "Leading-zero depth normalized to 8"

print_test_summary "test_arguments"
