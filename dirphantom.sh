#!/usr/bin/env bash
# ==============================================================================
# DirPhantom - Professional Bash-Based Web Directory Discovery Tool
# ==============================================================================
# Pure Bash (4.3+) implementation using standard Linux utilities and curl.
# ==============================================================================

set -u

readonly DIRPHANTOM_VERSION="1.0.0"

# Resolve script root directory reliably (including symlinks)
_resolve_script_dir() {
    local src="${BASH_SOURCE[0]}"
    while [[ -L "$src" ]]; do
        local dir
        dir="$(cd -P "$(dirname "$src")" && pwd)"
        src="$(readlink "$src")"
        [[ "$src" != /* ]] && src="${dir}/${src}"
    done
    cd -P "$(dirname "$src")" && pwd
}

DIRPHANTOM_ROOT="$(_resolve_script_dir)"
readonly DIRPHANTOM_ROOT
readonly DIRPHANTOM_LIB="${DIRPHANTOM_ROOT}/lib"

# Source core modules
# shellcheck source-path=SCRIPTDIR
# shellcheck source=lib/colors.sh
source "${DIRPHANTOM_LIB}/colors.sh"
# shellcheck source=lib/wordlist.sh
source "${DIRPHANTOM_LIB}/wordlist.sh"
# shellcheck source=lib/arguments.sh
source "${DIRPHANTOM_LIB}/arguments.sh"
# shellcheck source=lib/http.sh
source "${DIRPHANTOM_LIB}/http.sh"
# shellcheck source=lib/reporter.sh
source "${DIRPHANTOM_LIB}/reporter.sh"
# shellcheck source=lib/scanner.sh
source "${DIRPHANTOM_LIB}/scanner.sh"

# Verify Bash 4.3+ and required standard Linux utilities
check_dependencies() {
    local bash_major="${BASH_VERSINFO[0]:-0}"
    local bash_minor="${BASH_VERSINFO[1]:-0}"
    if [[ "$bash_major" -lt 4 ]] || { [[ "$bash_major" -eq 4 && "$bash_minor" -lt 3 ]]; }; then
        log_error "Bash 4.3+ is required (found ${BASH_VERSION:-unknown})."
        return 1
    fi

    # Required runtime commands genuinely invoked by dirphantom.sh and lib/*.sh
    # Optional commands (checked conditionally when used): tput (colors.sh), ps (scanner.sh)
    local -a required_cmds=(curl awk sed mktemp wc date tr dirname mkdir rm ln mkfifo mv sleep touch cat readlink)
    local -a missing=()
    local cmd
    for cmd in "${required_cmds[@]}"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done

    if [[ "${#missing[@]}" -gt 0 ]]; then
        log_error "Missing required dependencies: ${missing[*]} (please install curl and GNU coreutils/awk/sed)."
        return 1
    fi

    return 0
}

main() {
    init_colors

    if ! parse_arguments "$@"; then
        exit 1
    fi

    case "$ACTION_EXIT" in
        help)
            show_help
            exit 0
            ;;
        version)
            show_version
            exit 0
            ;;
    esac

    if ! check_dependencies; then
        exit 1
    fi

    if ! validate_arguments; then
        exit 1
    fi

    print_banner "$DIRPHANTOM_VERSION"

    run_scan
    exit $?
}

main "$@"
