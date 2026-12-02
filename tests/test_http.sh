#!/usr/bin/env bash
# ==============================================================================
# DirPhantom Tests - HTTP Engine (curl) Against Local Mock Server
# ==============================================================================

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR/..
# shellcheck source=tests/test_helpers.sh
source "${SCRIPT_DIR}/test_helpers.sh"
# shellcheck source=tests/mock_server.sh
source "${SCRIPT_DIR}/mock_server.sh"
# shellcheck source=lib/colors.sh
source "${TEST_ROOT}/lib/colors.sh"
# shellcheck source=lib/http.sh
source "${TEST_ROOT}/lib/http.sh"

NO_COLOR=1
init_colors

trap stop_mock_server EXIT
start_mock_server || exit 1
BASE="http://127.0.0.1:${MOCK_PORT}"

# 200 OK
res_200="$(http_probe "${BASE}/index.html" 5 2 "DirPhantomTest/1.0" 0)"
assert_eq "0" "$?" "200 probe returns exit 0"
IFS=$'\t' read -r st sz tm rd <<< "$res_200"
assert_eq "200" "$st" "HTTP 200 status extracted"
assert_eq "21" "$sz" "HTTP 200 size extracted (Welcome to MockServer)"
assert_ok "HTTP 200 response time is numeric" awk -v t="$tm" 'BEGIN { exit (t ~ /^[0-9]+(\.[0-9]+)?$/ ? 0 : 1) }'
assert_eq "" "$rd" "No redirect URL on 200"

# 404 Not Found
res_404="$(http_probe "${BASE}/does_not_exist" 5 2 "DirPhantomTest/1.0" 0)"
assert_eq "0" "$?" "404 probe returns exit 0"
IFS=$'\t' read -r st _ _ _ <<< "$res_404"
assert_eq "404" "$st" "HTTP 404 status extracted"

# 301 Redirect detection (must NOT follow redirect, must capture destination)
res_301="$(http_probe "${BASE}/admin" 5 2 "DirPhantomTest/1.0" 0)"
assert_eq "0" "$?" "301 probe returns exit 0"
IFS=$'\t' read -r st _ _ rd <<< "$res_301"
assert_eq "301" "$st" "HTTP 301 status extracted"
assert_eq "${BASE}/admin/" "$rd" "Redirect destination resolved properly"

# Custom User-Agent
res_ua_bad="$(http_probe "${BASE}/ua-check" 5 2 "WrongAgent/1.0" 0)"
IFS=$'\t' read -r st _ _ _ <<< "$res_ua_bad"
assert_eq "403" "$st" "Wrong User-Agent gets 403"

res_ua_good="$(http_probe "${BASE}/ua-check" 5 2 "CustomAgent/9.9" 0)"
IFS=$'\t' read -r st _ _ _ <<< "$res_ua_good"
assert_eq "200" "$st" "Custom User-Agent gets 200"

# Brackets / globbing characters in path (must not trigger curl URL globbing error)
res_brackets="$(http_probe "${BASE}/test[123]" 5 2 "DirPhantomTest/1.0" 0)"
assert_eq "0" "$?" "Bracketed path probe succeeds without curl globbing error"
IFS=$'\t' read -r st _ _ _ <<< "$res_brackets"
assert_eq "404" "$st" "Bracketed path returns real HTTP 404"

# Timeout handling (no fake HTTP response!)
res_timeout="$(http_probe "${BASE}/slow" 0.4 0.4 "DirPhantomTest/1.0" 0)"
rc_timeout=$?
assert_fail "Timed-out request returns non-zero" test "$rc_timeout" -eq 0
assert_contains "$res_timeout" "ERR" "Timed-out request reports ERR instead of fake status"

# Unreachable port error handling (no fake HTTP response!)
res_conn_err="$(http_probe "http://127.0.0.1:1/test" 2 1 "DirPhantomTest/1.0" 0)"
rc_conn=$?
assert_fail "Connection refused returns non-zero" test "$rc_conn" -eq 0
assert_contains "$res_conn_err" "ERR" "Connection error reports ERR instead of fake status"

print_test_summary "test_http"
