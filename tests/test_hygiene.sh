#!/usr/bin/env bash
# ==============================================================================
# DirPhantom Tests - Gitignore & Repository Hygiene Verification
# ==============================================================================

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR/..
# shellcheck source=tests/test_helpers.sh
source "${SCRIPT_DIR}/test_helpers.sh"

TMP_GIT="$(mktemp -d)"
trap 'rm -rf "$TMP_GIT"' EXIT

# Check results/.gitkeep exists in project
assert_ok "results/.gitkeep exists in project" test -f "${TEST_ROOT}/results/.gitkeep"

# Verify no waf.sh exists
assert_fail "No waf.sh in project root" test -e "${TEST_ROOT}/waf.sh"
assert_fail "No lib/waf.sh in project lib" test -e "${TEST_ROOT}/lib/waf.sh"

if command -v git >/dev/null 2>&1; then
    git init -q "$TMP_GIT"
    cp "${TEST_ROOT}/.gitignore" "${TMP_GIT}/.gitignore"

    # Ignored generated reports & runtime/credential/editor files
    for ignored_path in \
        "results/scan.json" \
        "results/out.csv" \
        "results/report.txt" \
        "scan_target.json" \
        "report_2026.csv" \
        "output_run.txt" \
        "dirphantom_report.json" \
        "scan.log" \
        "data.tsv" \
        "scratch.tmp" \
        ".env" \
        ".env.local" \
        "private.key" \
        "cert.pem" \
        ".vscode/settings.json"
    do
        assert_ok "git check-ignore ignores '$ignored_path'" \
            git -C "$TMP_GIT" check-ignore -q --no-index "$ignored_path"
    done

    # Preserved trackable files (including legitimate JSON/CSV and results/.gitkeep)
    for tracked_path in \
        "results/.gitkeep" \
        "config.json" \
        "package.json" \
        "tests/fixtures/sample.json" \
        "tests/fixtures/expected.csv" \
        "data/endpoints.csv" \
        "dirphantom.sh" \
        "lib/scanner.sh" \
        "tests/test_scanner.sh" \
        "README.md" \
        "LICENSE" \
        ".shellcheckrc"
    do
        assert_fail "git check-ignore preserves trackable file '$tracked_path'" \
            git -C "$TMP_GIT" check-ignore -q --no-index "$tracked_path"
    done
fi

print_test_summary "test_hygiene"
