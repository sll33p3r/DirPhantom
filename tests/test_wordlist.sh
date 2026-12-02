#!/usr/bin/env bash
# ==============================================================================
# DirPhantom Tests - Wordlist Validation, Extension Expansion & Deduplication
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

NO_COLOR=1
init_colors

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Create sample wordlist with comments, blank lines, CRLF, leading slashes, duplicates
WL_SAMPLE="${TMP_DIR}/sample.txt"
printf '# comment line\r\n\r\n  /admin  \r\nlogin\r\nadmin\r\nrobots.txt\r\ndir/\r\n' > "$WL_SAMPLE"

assert_ok "Valid wordlist passes" validate_wordlist "$WL_SAMPLE"
assert_fail "Nonexistent wordlist fails" validate_wordlist "${TMP_DIR}/missing.txt"
assert_fail "Directory path fails" validate_wordlist "$TMP_DIR"

WL_EMPTY="${TMP_DIR}/empty.txt"
: > "$WL_EMPTY"
assert_fail "Empty wordlist fails" validate_wordlist "$WL_EMPTY"

WL_COMMENTS="${TMP_DIR}/comments.txt"
printf '# only comments\n\n   # indented comment\n' > "$WL_COMMENTS"
assert_fail "Comments-only wordlist fails" validate_wordlist "$WL_COMMENTS"

# Test deduplication & cleaning without extensions
OUT_NO_EXT="$(generate_target_paths "$WL_SAMPLE" "")"
EXPECTED_NO_EXT=$'admin\nlogin\nrobots.txt\ndir/'
assert_eq "$EXPECTED_NO_EXT" "$OUT_NO_EXT" "Cleaned and deduplicated wordlist without extensions"

# Test extension expansion (avoids duplicating .txt on robots.txt and avoids dir/.php)
OUT_WITH_EXT="$(generate_target_paths "$WL_SAMPLE" "php,txt")"
EXPECTED_WITH_EXT=$'admin\nadmin.php\nadmin.txt\nlogin\nlogin.php\nlogin.txt\nrobots.txt\nrobots.txt.php\ndir/'
assert_eq "$EXPECTED_WITH_EXT" "$OUT_WITH_EXT" "Extension expansion skips dir/ and duplicate .txt"

# Test prepare_targets_file count
TARGETS_OUT="${TMP_DIR}/targets.txt"
COUNT="$(prepare_targets_file "$WL_SAMPLE" "php,txt" "$TARGETS_OUT")"
assert_eq "9" "$COUNT" "Prepared targets file line count matches"

# Test non-UTF8 / invalid multibyte bytes (like rockyou.txt) produce zero awk warnings
WL_BIN="${TMP_DIR}/multibyte.txt"
printf 'caf\xe9\nhello world\n\xff\xfeadmin\n' > "$WL_BIN"
BIN_ERR="${TMP_DIR}/bin.err"
BIN_OUT="$(LC_ALL=C.UTF-8 generate_target_paths "$WL_BIN" "" 2>"$BIN_ERR")"
BIN_ERR_TXT="$(cat "$BIN_ERR")"
assert_eq "" "$BIN_ERR_TXT" "No awk multibyte warnings on non-UTF8 wordlist"
assert_contains "$BIN_OUT" "hello%20world" "Internal spaces percent-encoded for curl safety"

print_test_summary "test_wordlist"
