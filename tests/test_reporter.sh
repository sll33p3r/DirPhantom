#!/usr/bin/env bash
# ==============================================================================
# DirPhantom Tests - Status Filtering & Report Generation (TXT / CSV / JSON)
# ==============================================================================

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR/..
# shellcheck source=tests/test_helpers.sh
source "${SCRIPT_DIR}/test_helpers.sh"
# shellcheck source=lib/colors.sh
source "${TEST_ROOT}/lib/colors.sh"
# shellcheck source=lib/reporter.sh
source "${TEST_ROOT}/lib/reporter.sh"

NO_COLOR=1
init_colors

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Status filtering tests
assert_ok "Default includes 200" should_record_status 200 "" ""
assert_ok "Default includes 301" should_record_status 301 "" ""
assert_ok "Default includes 403" should_record_status 403 "" ""
assert_fail "Default excludes 404" should_record_status 404 "" ""
assert_fail "Rejects 000" should_record_status 000 "" ""
assert_fail "Rejects ERR" should_record_status ERR "" ""

assert_ok "Match codes includes 200" should_record_status 200 "200,301" ""
assert_fail "Match codes excludes 403" should_record_status 403 "200,301" ""
assert_fail "Exclude overrides match" should_record_status 301 "200,301" "301"
assert_ok "Exclude only allows non-excluded 404 if explicitly not excluded" should_record_status 200 "" "403,404"

# Prepare sample TSV with special characters (quotes, commas, backslashes)
TSV_FILE="${TMP_DIR}/sample.tsv"
{
    printf '200\t128\t0.015\thttp://127.0.0.1:8080/index.html\t\n'
    printf '302\t0\t0.008\thttp://127.0.0.1:8080/quote-redir\thttp://127.0.0.1:8080/search?q="a,b"&x=1\n'
    printf '403\t54\t0.011\thttp://127.0.0.1:8080/secret\t\n'
} > "$TSV_FILE"

# Generate TXT
TXT_OUT="${TMP_DIR}/report.txt"
assert_ok "Generate TXT report" generate_report "$TSV_FILE" "$TXT_OUT" "txt" "http://127.0.0.1:8080" "/tmp/wl.txt" 50 3 0 1.25
TXT_CONTENT="$(cat "$TXT_OUT")"
assert_contains "$TXT_CONTENT" "DirPhantom Scan Report" "TXT header present"
assert_contains "$TXT_CONTENT" "http://127.0.0.1:8080/index.html" "TXT contains URL"
assert_contains "$TXT_CONTENT" "302" "TXT contains 302 status"

# Generate CSV
CSV_OUT="${TMP_DIR}/report.csv"
assert_ok "Generate CSV report" generate_report "$TSV_FILE" "$CSV_OUT" "csv" "http://127.0.0.1:8080" "/tmp/wl.txt" 50 3 0 1.25
CSV_CONTENT="$(cat "$CSV_OUT")"
assert_contains "$CSV_CONTENT" "url,http_status,response_size,response_time,redirect_destination" "CSV header present"
assert_contains "$CSV_CONTENT" '"http://127.0.0.1:8080/search?q=""a,b""&x=1"' "CSV properly quotes and escapes commas/quotes"

# Generate JSON
JSON_OUT="${TMP_DIR}/report.json"
assert_ok "Generate JSON report" generate_report "$TSV_FILE" "$JSON_OUT" "json" "http://127.0.0.1:8080" "/tmp/wl.txt" 50 3 0 1.25
JSON_CONTENT="$(cat "$JSON_OUT")"
assert_contains "$JSON_CONTENT" '"tool": "DirPhantom"' "JSON tool field present"
assert_contains "$JSON_CONTENT" '"total_requests": 50' "JSON summary total_requests"
assert_contains "$JSON_CONTENT" '"discovered": 3' "JSON summary discovered"
assert_contains "$JSON_CONTENT" '"redirect_destination": "http://127.0.0.1:8080/search?q=\"a,b\"&x=1"' "JSON escapes quotes in redirect"
assert_contains "$JSON_CONTENT" '"redirect_destination": null' "JSON null for empty redirect"

# Validate JSON structure with python3 if available, or awk/grep structural check
if command -v python3 >/dev/null 2>&1; then
    assert_ok "Generated JSON parses cleanly" python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert len(d['results'])==3" "$JSON_OUT"
fi

# Empty TSV JSON check
EMPTY_TSV="${TMP_DIR}/empty.tsv"
: > "$EMPTY_TSV"
EMPTY_JSON="${TMP_DIR}/empty.json"
assert_ok "Generate empty JSON report" generate_report "$EMPTY_TSV" "$EMPTY_JSON" "json" "http://127.0.0.1:8080" "/tmp/wl.txt" 10 0 0 0.5
if command -v python3 >/dev/null 2>&1; then
    assert_ok "Empty JSON parses cleanly" python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d['results']==[]" "$EMPTY_JSON"
fi

print_test_summary "test_reporter"
