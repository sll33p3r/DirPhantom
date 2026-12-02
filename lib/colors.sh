#!/usr/bin/env bash
# ==============================================================================
# DirPhantom - Terminal Colors & UI Helpers
# ==============================================================================

# Guard against multiple sourcing
[[ -n "${_DIRPHANTOM_COLORS_LOADED:-}" ]] && return 0
_DIRPHANTOM_COLORS_LOADED=1

# Initialize color variables (uses ANSI codes with tput/TTY awareness)
init_colors() {
    local use_color=0
    if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != "dumb" ]]; then
        use_color=1
    fi
    if [[ "${FORCE_COLOR:-0}" -eq 1 ]]; then
        use_color=1
    fi

    if [[ "$use_color" -eq 1 ]]; then
        if command -v tput >/dev/null 2>&1 && tput colors >/dev/null 2>&1; then
            C_RESET="$(tput sgr0 2>/dev/null || printf '\033[0m')"
            C_BOLD="$(tput bold 2>/dev/null || printf '\033[1m')"
        else
            C_RESET=$'\033[0m'
            C_BOLD=$'\033[1m'
        fi
        C_RED=$'\033[0;31m'
        C_GREEN=$'\033[0;32m'
        C_YELLOW=$'\033[0;33m'
        C_BLUE=$'\033[0;34m'
        C_MAGENTA=$'\033[0;35m'
        C_CYAN=$'\033[0;36m'
        C_WHITE=$'\033[0;97m'
        C_GRAY=$'\033[0;90m'
    else
        C_RESET=""
        C_BOLD=""
        C_RED=""
        C_GREEN=""
        C_YELLOW=""
        C_BLUE=""
        C_MAGENTA=""
        C_CYAN=""
        C_WHITE=""
        C_GRAY=""
    fi
}

# Return color escape sequence for an HTTP status code
status_color() {
    local code="$1"
    case "$code" in
        2*) printf '%s' "${C_GREEN}${C_BOLD}" ;;
        3*) printf '%s' "${C_CYAN}${C_BOLD}" ;;
        401|403) printf '%s' "${C_YELLOW}${C_BOLD}" ;;
        4*) printf '%s' "${C_MAGENTA}" ;;
        5*) printf '%s' "${C_RED}${C_BOLD}" ;;
        *)  printf '%s' "${C_GRAY}" ;;
    esac
}

# Print cyber-themed DirPhantom banner
print_banner() {
    local version="${1:-1.0.0}"
    [[ "${QUIET:-0}" -eq 1 ]] && return 0

    printf '%s' "${C_CYAN}${C_BOLD}"
    cat <<'EOF'
  ____  _      ____  _                 _
 |  _ \(_)_ __|  _ \| |__   __ _ _ __ | |_ ___  _ __ ___
 | | | | | '__| |_) | '_ \ / _` | '_ \| __/ _ \| '_ ` _ \
 | |_| | | |  |  __/| | | | (_| | | | | || (_) | | | | | |
 |____/|_|_|  |_|   |_| |_|\__,_|_| |_|\__\___/|_| |_| |_|
EOF
    printf '%s' "${C_RESET}"
    printf '  %sDirPhantom v%s%s %s:: Bash-Based Web Directory Discovery Engine%s\n' \
        "${C_MAGENTA}${C_BOLD}" "$version" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    printf '  %s================================================================%s\n' \
        "${C_GRAY}" "${C_RESET}"
}

# Print horizontal divider
print_divider() {
    [[ "${QUIET:-0}" -eq 1 ]] && return 0
    printf '%s------------------------------------------------------------------%s\n' \
        "${C_GRAY}" "${C_RESET}"
}

# Clear current terminal line (for live progress updates)
clear_progress_line() {
    if [[ -t 1 ]]; then
        printf '\r\033[K'
    fi
}

# Hide / restore cursor on interactive terminals
ui_hide_cursor() {
    if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
        tput civis 2>/dev/null || true
    fi
}

ui_show_cursor() {
    if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
        tput cnorm 2>/dev/null || true
    fi
}

# Logging helpers
log_info() {
    [[ "${QUIET:-0}" -eq 1 ]] && return 0
    printf '%s[*]%s %s\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "$*"
}

log_success() {
    printf '%s[+]%s %s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "$*"
}

log_warn() {
    printf '%s[!]%s %s\n' "${C_YELLOW}${C_BOLD}" "${C_RESET}" "$*" >&2
}

log_error() {
    printf '%s[-]%s %s\n' "${C_RED}${C_BOLD}" "${C_RESET}" "$*" >&2
}

log_verbose() {
    [[ "${VERBOSE:-0}" -eq 1 && "${QUIET:-0}" -eq 0 ]] || return 0
    clear_progress_line
    printf '%s[v]%s %s\n' "${C_GRAY}" "${C_RESET}" "$*"
}
