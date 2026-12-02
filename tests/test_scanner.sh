#!/usr/bin/env bash
# ==============================================================================
# DirPhantom Tests - Integration: Concurrency, Rate Limit, Recursion, Cleanup, SIGINT
# ==============================================================================

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR/..
# shellcheck source=tests/test_helpers.sh
source "${SCRIPT_DIR}/test_helpers.sh"
# shellcheck source=tests/mock_server.sh
source "${SCRIPT_DIR}/mock_server.sh"

trap stop_mock_server EXIT
start_mock_server || exit 1

BASE="http://127.0.0.1:${MOCK_PORT}"
DIRPHANTOM="${TEST_ROOT}/dirphantom.sh"
TMP_DIR="$(mktemp -d)"

cleanup_all() {
    rm -rf "$TMP_DIR"
    stop_mock_server
}
trap cleanup_all EXIT

# 1. Basic discovery + extensions + JSON output + duplicate filtering
WL_BASIC="${TMP_DIR}/basic.txt"
printf 'index.html\nrobots.txt\nlogin\nlogin\nadmin\nsecret\nredirect-ext\nmissing\n' > "$WL_BASIC"
OUT_JSON="${TMP_DIR}/scan1.json"

: > "$MOCK_LOG_FILE"
run_out="$(NO_COLOR=1 "$DIRPHANTOM" -u "$BASE" -w "$WL_BASIC" -t 4 -e php,txt -o "$OUT_JSON" 2>&1)"
assert_eq "0" "$?" "Basic scan exits 0"

# Verify findings in output
assert_contains "$run_out" "${BASE}/index.html" "Discovers index.html"
assert_contains "$run_out" "${BASE}/login.php" "Discovers login.php via -e php"
assert_contains "$run_out" "${BASE}/admin" "Discovers /admin 301"
assert_contains "$run_out" "${BASE}/secret" "Discovers /secret 403"
assert_contains "$run_out" "${BASE}/redirect-ext" "Discovers /redirect-ext 302"
assert_not_contains "$run_out" "${BASE}/missing" "Excludes 404 by default"

# Verify duplicate "login" in wordlist did not cause duplicate requests to /login
login_hits="$(grep -cE $'\t/login$' "$MOCK_LOG_FILE" || true)"
assert_eq "1" "$login_hits" "Duplicate wordlist entry 'login' requested exactly once"

# 2. Match codes & exclude codes + custom User-Agent
WL_CODES="${TMP_DIR}/codes.txt"
printf 'index.html\nsecret\nprivate\nua-check\n' > "$WL_CODES"
OUT_CSV="${TMP_DIR}/codes.csv"

NO_COLOR=1 "$DIRPHANTOM" -u "$BASE" -w "$WL_CODES" -mc 200 --user-agent "CustomAgent/9.9" -o "$OUT_CSV" -q >/dev/null 2>&1
assert_eq "0" "$?" "Match codes scan exits 0"
csv_data="$(cat "$OUT_CSV")"
assert_contains "$csv_data" "${BASE}/index.html,200" "CSV contains 200 index.html"
assert_contains "$csv_data" "${BASE}/ua-check,200" "Custom User-Agent accepted on /ua-check"
assert_not_contains "$csv_data" "/secret," "Match-codes 200 excludes 403"
assert_not_contains "$csv_data" "/private," "Match-codes 200 excludes 401"

# 3. Concurrency check: 4 paths each sleeping 0.4s with -t 4 should take < 1.2s (sequential would be >= 1.6s)
WL_CONC="${TMP_DIR}/conc.txt"
printf 'conctest1\nconctest2\nconctest3\nconctest4\n' > "$WL_CONC"
t_start="$(date +%s.%N)"
NO_COLOR=1 "$DIRPHANTOM" -u "$BASE" -w "$WL_CONC" -t 4 -q >/dev/null 2>&1
t_end="$(date +%s.%N)"
conc_elapsed="$(awk -v s="$t_start" -v e="$t_end" 'BEGIN { printf "%.3f", e - s }')"
assert_ok "Concurrency (-t 4) runs 4x0.4s in < 1.2s (actual: ${conc_elapsed}s)" \
    awk -v d="$conc_elapsed" 'BEGIN { exit (d < 1.2 ? 0 : 1) }'

# 4. Rate limiting check: 4 paths with --delay 0.2 should take >= 0.55s
WL_RATE="${TMP_DIR}/rate.txt"
printf 'index.html\nrobots.txt\nsecret\nprivate\n' > "$WL_RATE"
t_start="$(date +%s.%N)"
NO_COLOR=1 "$DIRPHANTOM" -u "$BASE" -w "$WL_RATE" -t 4 --delay 0.2 -q >/dev/null 2>&1
t_end="$(date +%s.%N)"
rate_elapsed="$(awk -v s="$t_start" -v e="$t_end" 'BEGIN { printf "%.3f", e - s }')"
assert_ok "Rate limiting (--delay 0.2) enforces >= 0.55s for 4 requests (actual: ${rate_elapsed}s)" \
    awk -v d="$rate_elapsed" 'BEGIN { exit (d >= 0.55 ? 0 : 1) }'

# 5. Recursive discovery with depth limit & external redirect safety
WL_REC="${TMP_DIR}/rec.txt"
printf 'admin\nusers\ndeep\npanel\ntreasure\nredirect-ext\n' > "$WL_REC"
OUT_REC1="${TMP_DIR}/rec_d1.txt"
OUT_REC3="${TMP_DIR}/rec_d3.txt"

NO_COLOR=1 "$DIRPHANTOM" -u "$BASE" -w "$WL_REC" -t 4 -e php,txt -r --depth 1 -o "$OUT_REC1" -q >/dev/null 2>&1
rec1_data="$(cat "$OUT_REC1")"
assert_contains "$rec1_data" "${BASE}/admin/panel.php" "Depth 1 discovers /admin/panel.php"
assert_contains "$rec1_data" "${BASE}/admin/users" "Depth 1 discovers /admin/users"
assert_not_contains "$rec1_data" "/admin/users/deep/treasure.txt" "Depth 1 stops before depth 3 file"
assert_not_contains "$rec1_data" "external.example.org/login/admin" "External redirect is NOT recursed into"

NO_COLOR=1 "$DIRPHANTOM" -u "$BASE" -w "$WL_REC" -t 4 -e php,txt -r --depth 3 -o "$OUT_REC3" -q >/dev/null 2>&1
rec3_data="$(cat "$OUT_REC3")"
assert_contains "$rec3_data" "${BASE}/admin/users/deep/treasure.txt" "Depth 3 discovers /admin/users/deep/treasure.txt"

_count_dirphantom_tmpdirs() {
    find "${TMPDIR:-/tmp}" -maxdepth 1 -type d -name 'dirphantom.*' 2>/dev/null | wc -l | tr -d '[:space:]'
}

# 6. Temp file cleanup check
before_tmp="$(_count_dirphantom_tmpdirs)"
NO_COLOR=1 "$DIRPHANTOM" -u "$BASE" -w "$WL_RATE" -t 2 -q >/dev/null 2>&1
after_tmp="$(_count_dirphantom_tmpdirs)"
assert_eq "$before_tmp" "$after_tmp" "No leftover temporary directories after normal scan"

# Helper: wait up to N iterations (0.05s each) for a condition command to succeed
_wait_until() {
    local max_iters="$1"
    shift
    local i=0
    while [[ "$i" -lt "$max_iters" ]]; do
        if "$@" 2>/dev/null; then
            return 0
        fi
        sleep 0.05
        i=$((i + 1))
    done
    return 1
}

# 7. Graceful CTRL+C (SIGINT) handling + temp cleanup + zero orphan processes
# Use job control (set -m) so backgrounded dirphantom does not inherit SIG_IGN for SIGINT
WL_SLOW="${TMP_DIR}/slow.txt"
for i in $(seq 1 20); do
    printf 'slow?i=%d\n' "$i" >> "$WL_SLOW"
done

: > "$MOCK_LOG_FILE"
sigint_rc=0
(
    set -m
    NO_COLOR=1 "$DIRPHANTOM" -u "$BASE" -w "$WL_SLOW" -t 2 --delay 0.3 -q >"${TMP_DIR}/sigint.out" 2>"${TMP_DIR}/sigint.err" &
    dp_pid=$!
    # Wait deterministically until at least one request reaches mock server
    _wait_until 100 test -s "$MOCK_LOG_FILE" || true
    kill -INT "$dp_pid" 2>/dev/null || true
    wait "$dp_pid" 2>/dev/null
    exit $?
)
sigint_rc=$?

assert_eq "130" "$sigint_rc" "SIGINT returns exit code 130"
sigint_err="$(cat "${TMP_DIR}/sigint.err")"
assert_contains "$sigint_err" "Interrupt received" "SIGINT logs graceful interrupt message"

after_sigint_tmp="$(_count_dirphantom_tmpdirs)"
assert_eq "$before_tmp" "$after_sigint_tmp" "No leftover temporary directories after SIGINT"

# Check no leftover curl hitting our mock port
orphan_curls="$(pgrep -fc "^curl .*127\.0\.0\.1:${MOCK_PORT}" || true)"
assert_eq "0" "$orphan_curls" "Zero orphan curl processes after SIGINT"

# 8. Large wordlist (>100k lines) live streaming starts immediately without blocking
WL_HUGE="${TMP_DIR}/huge.txt"
{
    printf 'index.html\n'
    awk 'BEGIN { for (i = 1; i <= 100050; i++) printf "slow?n=%d\n", i }'
} > "$WL_HUGE"

(
    set -m
    NO_COLOR=1 "$DIRPHANTOM" -u "$BASE" -w "$WL_HUGE" -t 2 --delay 0.1 >"${TMP_DIR}/huge.out" 2>"${TMP_DIR}/huge.err" &
    dp_pid=$!
    # Wait deterministically until index.html hit appears on live stdout
    _wait_until 100 grep -q "${BASE}/index.html" "${TMP_DIR}/huge.out" || true
    kill -INT "$dp_pid" 2>/dev/null || true
    wait "$dp_pid" 2>/dev/null || true
)
huge_out="$(cat "${TMP_DIR}/huge.out")"
assert_contains "$huge_out" "${BASE}/index.html" "Large (>100k) wordlist streams and prints live hit immediately"

# ==============================================================================
# 9. Comprehensive Lock Synchronization Regression Tests (Scenarios 1-9)
# ==============================================================================
# shellcheck source=lib/colors.sh
source "${TEST_ROOT}/lib/colors.sh"
# shellcheck source=lib/scanner.sh
source "${TEST_ROOT}/lib/scanner.sh"
NO_COLOR=1
init_colors

LOCK_TEST_DIR="${TMP_DIR}/lock_tests"
mkdir -p "$LOCK_TEST_DIR"
WORK_DIR="$LOCK_TEST_DIR"

# Scenario 1: Two workers attempting to acquire the same lock (strict mutual exclusion)
L1="${LOCK_TEST_DIR}/s1.lock"
S1_LOG="${LOCK_TEST_DIR}/s1.log"
S1_W1_ACQ="${LOCK_TEST_DIR}/s1.w1_acq"
S1_W2_WAIT="${LOCK_TEST_DIR}/s1.w2_wait"
S1_GATE="${LOCK_TEST_DIR}/s1.gate"
: > "$S1_LOG"

(
    _acquire_lock "$L1" || exit 1
    printf 'w1_enter\n' >> "$S1_LOG"
    : > "$S1_W1_ACQ"
    _wait_until 100 test -f "$S1_GATE" || true
    printf 'w1_exit\n' >> "$S1_LOG"
    _release_lock "$L1" || exit 1
) &
p_s1_w1=$!

_wait_until 100 test -f "$S1_W1_ACQ"
(
    : > "$S1_W2_WAIT"
    _acquire_lock "$L1" || exit 1
    printf 'w2_enter\n' >> "$S1_LOG"
    printf 'w2_exit\n' >> "$S1_LOG"
    _release_lock "$L1" || exit 1
) &
p_s1_w2=$!

_wait_until 100 test -f "$S1_W2_WAIT"
# Confirm w2 has not entered while w1 holds lock
assert_not_contains "$(cat "$S1_LOG")" "w2_enter" "Scenario 1: Second worker blocked while first holds lock"
: > "$S1_GATE"
wait "$p_s1_w1" "$p_s1_w2"
assert_eq $'w1_enter\nw1_exit\nw2_enter\nw2_exit' "$(cat "$S1_LOG")" "Scenario 1: Two workers serialized strictly"

# Scenario 2: Worker paused immediately after lock creation (using SIGSTOP/SIGCONT)
L2="${LOCK_TEST_DIR}/s2.lock"
S2_ACQ="${LOCK_TEST_DIR}/s2.acq"
(
    _acquire_lock "$L2" || exit 1
    : > "$S2_ACQ"
    # Hold lock until parent unpauses and signals finish
    _wait_until 200 test -f "${LOCK_TEST_DIR}/s2.done" || true
    _release_lock "$L2" || exit 1
) &
p_s2_w1=$!
_wait_until 100 test -f "$S2_ACQ"
kill -STOP "$p_s2_w1" 2>/dev/null || true

(
    LOCK_STALE_CHECK_INTERVAL=2 _acquire_lock "$L2" || exit 1
    : > "${LOCK_TEST_DIR}/s2.w2_got"
    _release_lock "$L2" || exit 1
) &
p_s2_w2=$!

# Let w2 run several stale-check cycles while w1 is paused
sleep 0.08
assert_fail "Scenario 2: Waiter does not steal lock from paused holder" test -f "${LOCK_TEST_DIR}/s2.w2_got"
kill -CONT "$p_s2_w1" 2>/dev/null || true
: > "${LOCK_TEST_DIR}/s2.done"
wait "$p_s2_w1" "$p_s2_w2"
assert_ok "Scenario 2: Waiter acquires lock after paused holder resumes and releases" test -f "${LOCK_TEST_DIR}/s2.w2_got"

# Scenario 3: Empty and malformed lock metadata are NEVER classified as stale
L3_EMPTY="${LOCK_TEST_DIR}/s3_empty.lock"
: > "$L3_EMPTY"
(
    LOCK_STALE_CHECK_INTERVAL=2 _acquire_lock "$L3_EMPTY"
    printf '%s\n' "$?" > "${LOCK_TEST_DIR}/s3_empty.rc"
) &
p_s3_empty=$!
sleep 0.08
assert_ok "Scenario 3a: Empty lock file is NOT deleted as stale" test -f "$L3_EMPTY"
: > "${LOCK_TEST_DIR}/stop"
wait "$p_s3_empty" || true
rm -f "${LOCK_TEST_DIR}/stop"
assert_eq "1" "$(cat "${LOCK_TEST_DIR}/s3_empty.rc")" "Scenario 3a: Empty lock contender aborts cleanly on stop without stealing"
assert_ok "Scenario 3a: Empty lock file remains intact after abort" test -f "$L3_EMPTY"
rm -f "$L3_EMPTY"

L3_BAD="${LOCK_TEST_DIR}/s3_bad.lock"
printf 'not_a_pid\n' > "$L3_BAD"
(
    LOCK_STALE_CHECK_INTERVAL=2 _acquire_lock "$L3_BAD"
    printf '%s\n' "$?" > "${LOCK_TEST_DIR}/s3_bad.rc"
) &
p_s3_bad=$!
sleep 0.08
assert_ok "Scenario 3b: Malformed lock file is NOT deleted as stale" test -f "$L3_BAD"
: > "${LOCK_TEST_DIR}/stop"
wait "$p_s3_bad" || true
rm -f "${LOCK_TEST_DIR}/stop"
assert_eq "1" "$(cat "${LOCK_TEST_DIR}/s3_bad.rc")" "Scenario 3b: Malformed lock contender aborts cleanly on stop"
assert_eq "not_a_pid" "$(cat "$L3_BAD")" "Scenario 3b: Malformed lock content untouched"
rm -f "$L3_BAD"

# Scenario 4: Stale lock recovery (including dead reaper recovery)
L4="${LOCK_TEST_DIR}/s4.lock"
( exit 0 ) &
dead_s4=$!
wait "$dead_s4" || true
printf '%s stale_tok_4\n' "$dead_s4" > "$L4"
printf '%s dead_reap_tok\n' "$dead_s4" > "${L4}.reap"
LOCK_STALE_CHECK_INTERVAL=2 _acquire_lock "$L4"
assert_eq "0" "$?" "Scenario 4: Stale lock and dead reaper with dead PID are recovered"
read -r l4_pid _ < "$L4"
assert_eq "${BASHPID:-$$}" "$l4_pid" "Scenario 4: Recovered lock records new live owner PID"
assert_fail "Scenario 4: Dead reaper lock cleaned up" test -e "${L4}.reap"
_release_lock "$L4"
assert_fail "Scenario 4: Recovered lock removed on release" test -e "$L4"

# Scenario 5: Active lock protection across repeated stale checks
L5="${LOCK_TEST_DIR}/s5.lock"
S5_ACQ="${LOCK_TEST_DIR}/s5.acq"
S5_DONE="${LOCK_TEST_DIR}/s5.done"
(
    _acquire_lock "$L5" || exit 1
    : > "$S5_ACQ"
    _wait_until 200 test -f "$S5_DONE" || true
    _release_lock "$L5" || exit 1
) &
p_s5_w1=$!
_wait_until 100 test -f "$S5_ACQ"
read -r w1_s5_pid w1_s5_tok < "$L5"

(
    LOCK_STALE_CHECK_INTERVAL=2 _acquire_lock "$L5" || exit 1
    : > "${LOCK_TEST_DIR}/s5.w2_got"
    _release_lock "$L5" || exit 1
) &
p_s5_w2=$!

sleep 0.08
read -r cur_s5_pid cur_s5_tok < "$L5"
assert_eq "$w1_s5_pid" "$cur_s5_pid" "Scenario 5: Live owner PID unchanged despite stale checks"
assert_eq "$w1_s5_tok" "$cur_s5_tok" "Scenario 5: Live owner token unchanged despite stale checks"
: > "$S5_DONE"
wait "$p_s5_w1" "$p_s5_w2"
assert_ok "Scenario 5: Contender acquires after live owner releases" test -f "${LOCK_TEST_DIR}/s5.w2_got"

# Scenario 6: Ownership verification during release (non-owner + wrong token)
L6="${LOCK_TEST_DIR}/s6.lock"
S6_ACQ="${LOCK_TEST_DIR}/s6.acq"
S6_DONE="${LOCK_TEST_DIR}/s6.done"
(
    _acquire_lock "$L6" || exit 1
    : > "$S6_ACQ"
    _wait_until 100 test -f "$S6_DONE" || true
    _release_lock "$L6" || exit 1
) &
p_s6_w1=$!
_wait_until 100 test -f "$S6_ACQ"
assert_fail "Scenario 6a: Non-owner process cannot release active lock" _release_lock "$L6"
assert_ok "Scenario 6a: Lock file remains intact after non-owner release attempt" test -f "$L6"
: > "$S6_DONE"
wait "$p_s6_w1"
assert_eq "0" "$?" "Scenario 6a: True owner released lock successfully"
assert_fail "Scenario 6a: Lock file removed after true owner release" test -e "$L6"

L6B="${LOCK_TEST_DIR}/s6b.lock"
printf '%s wrong_token_999\n' "${BASHPID:-$$}" > "$L6B"
_HELD_LOCK_TOKENS["$L6B"]="expected_token_111"
assert_fail "Scenario 6b: Same-PID wrong-token release is rejected" _release_lock "$L6B"
assert_ok "Scenario 6b: Lock preserved when token mismatches" test -f "$L6B"
unset '_HELD_LOCK_TOKENS[$L6B]' 2>/dev/null || true
rm -f "$L6B"

# Scenario 7: Lock release followed by immediate reacquisition
L7="${LOCK_TEST_DIR}/s7.lock"
_acquire_lock "$L7"
assert_eq "0" "$?" "Scenario 7: Initial lock acquisition succeeds"
read -r _ tok1 < "$L7"
_release_lock "$L7"
assert_eq "0" "$?" "Scenario 7: Initial lock release succeeds"
_acquire_lock "$L7"
assert_eq "0" "$?" "Scenario 7: Immediate reacquisition succeeds"
read -r _ tok2 < "$L7"
assert_fail "Scenario 7: Reacquired lock has a distinct token" test "$tok1" = "$tok2"
_release_lock "$L7"
assert_eq "0" "$?" "Scenario 7: Second release succeeds"

# Scenario 8: Worker interruption during lock acquisition
L8="${LOCK_TEST_DIR}/s8.lock"
S8_ACQ="${LOCK_TEST_DIR}/s8.acq"
S8_DONE="${LOCK_TEST_DIR}/s8.done"
S8_W2_SPIN="${LOCK_TEST_DIR}/s8.w2_spin"
(
    _acquire_lock "$L8" || exit 1
    : > "$S8_ACQ"
    _wait_until 100 test -f "$S8_DONE" || true
    _release_lock "$L8" || exit 1
) &
p_s8_w1=$!
_wait_until 100 test -f "$S8_ACQ"

(
    trap 'rm -f "${L8}.stage.${BASHPID:-$$}"; exit 130' INT TERM
    : > "$S8_W2_SPIN"
    _acquire_lock "$L8"
) &
p_s8_w2=$!
_wait_until 100 test -f "$S8_W2_SPIN"
sleep 0.03
kill -TERM "$p_s8_w2" 2>/dev/null || true
wait "$p_s8_w2" 2>/dev/null
s8_rc=$?
assert_eq "130" "$s8_rc" "Scenario 8: Interrupted contender exits cleanly without acquiring"
assert_ok "Scenario 8: Interrupted contender did not delete holder's lock" test -f "$L8"
leftover_stages="$(find "$LOCK_TEST_DIR" -maxdepth 1 -name 's8.lock.stage.*' | wc -l | tr -d '[:space:]')"
assert_eq "0" "$leftover_stages" "Scenario 8: Zero leftover stage files after worker interruption"
: > "$S8_DONE"
wait "$p_s8_w1"

# Scenario 9: Multiple simultaneous workers (12 workers x 3 rounds with stale pre-seed)
L9="${LOCK_TEST_DIR}/s9.lock"
S9_LOG="${LOCK_TEST_DIR}/s9.log"
: > "$S9_LOG"
( exit 0 ) &
dead_s9=$!
wait "$dead_s9" || true
printf '%s stale_s9\n' "$dead_s9" > "$L9"

s9_pids=()
for w in $(seq 1 12); do
    (
        for round in 1 2 3; do
            LOCK_STALE_CHECK_INTERVAL=2 _acquire_lock "$L9" || exit 1
            printf 'enter %s:%s\n' "$w" "$round" >> "$S9_LOG"
            printf 'leave %s:%s\n' "$w" "$round" >> "$S9_LOG"
            _release_lock "$L9" || exit 1
        done
    ) &
    s9_pids+=("$!")
done

s9_ok=1
for wp in "${s9_pids[@]}"; do
    if ! wait "$wp"; then
        s9_ok=0
    fi
done
assert_eq "1" "$s9_ok" "Scenario 9: All 12 simultaneous workers completed 3 rounds each"
assert_eq "72" "$(wc -l < "$S9_LOG" | tr -d '[:space:]')" "Scenario 9: Log contains exact 72 enter/leave lines"
interleaved="$(awk '
    NR % 2 == 1 { if ($1 != "enter") bad=1; id=$2 }
    NR % 2 == 0 { if ($1 != "leave" || $2 != id) bad=1 }
    END { print bad + 0 }
' "$S9_LOG")"
assert_eq "0" "$interleaved" "Scenario 9: Zero interleaved critical sections across 12 concurrent workers"
leftover_s9="$(find "$LOCK_TEST_DIR" -maxdepth 1 -name 's9.lock*' | wc -l | tr -d '[:space:]')"
assert_eq "0" "$leftover_s9" "Scenario 9: Zero orphaned lock, reap, or stage files"

print_test_summary "test_scanner"
