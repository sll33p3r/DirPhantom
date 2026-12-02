#!/usr/bin/env bash
# ==============================================================================
# DirPhantom - CLI Argument Parsing & Validation
# ==============================================================================

[[ -n "${_DIRPHANTOM_ARGUMENTS_LOADED:-}" ]] && return 0
_DIRPHANTOM_ARGUMENTS_LOADED=1

# Default configuration values
init_default_config() {
    if [[ -z "${DIRPHANTOM_VERSION:-}" ]]; then
        DIRPHANTOM_VERSION="1.0.0"
    fi
    TARGET_URL=""
    WORDLIST=""
    THREADS=10
    EXTENSIONS=""
    OUTPUT_FILE=""
    OUTPUT_FORMAT=""
    EXCLUDE_CODES=""
    MATCH_CODES=""
    TIMEOUT=10
    CONNECT_TIMEOUT=5
    RECURSIVE=0
    MAX_DEPTH=2
    DELAY=0
    USER_AGENT="DirPhantom/${DIRPHANTOM_VERSION}"
    VERBOSE=0
    QUIET=0
    INSECURE=0
    ACTION_EXIT=""
}

show_version() {
    printf 'DirPhantom v%s\n' "${DIRPHANTOM_VERSION:-1.0.0}"
}

show_help() {
    cat <<EOF
DirPhantom v${DIRPHANTOM_VERSION:-1.0.0} - Professional Bash-Based Web Directory Discovery Tool

USAGE:
  ./dirphantom.sh -u <URL> -w <WORDLIST> [OPTIONS]

REQUIRED ARGUMENTS:
  -u, --url <URL>              Target base URL (http:// or https://)
  -w, --wordlist <FILE>        Path to wordlist file

OPTIONAL ARGUMENTS:
  -t, --threads <N>            Concurrent worker threads (default: 10)
  -e, --extensions <LIST>      Comma-separated extensions (e.g. php,html,txt)
  -o, --output <FILE>          Output report file (.txt, .csv, .json)
      --format <FMT>           Explicit output format: txt, csv, json
  -x, --exclude <CODES>        Comma-separated HTTP codes to exclude (default: 404)
  -mc, --match-codes <CODES>   Comma-separated HTTP codes to match
      --timeout <SEC>          Maximum request timeout in seconds (default: 10)
      --connect-timeout <SEC>  Connection timeout in seconds (default: 5)
  -r, --recursive              Enable recursive directory discovery
      --depth <N>              Maximum recursion depth (default: 2)
      --delay <SEC>            Delay between requests per worker in seconds (default: 0)
      --user-agent <STRING>    Custom User-Agent header
  -k, --insecure               Allow insecure TLS/SSL certificates
  -v, --verbose                Enable detailed verbose output
  -q, --quiet                  Minimal output (only findings and errors)
      --version                Show version information and exit
  -h, --help                   Show this help menu and exit

EXAMPLES:
  ./dirphantom.sh -u https://example.com -w /usr/share/wordlists/dirb/common.txt
  ./dirphantom.sh -u http://127.0.0.1:8080 -w words.txt -t 20 -e php,html,txt -o results/scan.json
  ./dirphantom.sh -u https://example.com -w words.txt -mc 200,301,302,403 -r --depth 3
  ./dirphantom.sh -u https://example.com -w words.txt -x 404,403 --delay 0.2 --timeout 5
EOF
}

# Helper to verify a flag has a following argument value
_require_arg_value() {
    local flag="$1"
    local argc="$2"
    if [[ "$argc" -lt 2 ]]; then
        log_error "Option '$flag' requires an argument."
        return 1
    fi
    return 0
}

parse_arguments() {
    init_default_config

    if [[ $# -eq 0 ]]; then
        log_error "No arguments provided. Use -h or --help for usage."
        return 1
    fi

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                ACTION_EXIT="help"
                return 0
                ;;
            --version)
                ACTION_EXIT="version"
                return 0
                ;;
            -u|--url)
                _require_arg_value "$1" "$#" || return 1
                TARGET_URL="$2"
                shift 2
                ;;
            --url=*)
                TARGET_URL="${1#*=}"
                shift
                ;;
            -w|--wordlist)
                _require_arg_value "$1" "$#" || return 1
                WORDLIST="$2"
                shift 2
                ;;
            --wordlist=*)
                WORDLIST="${1#*=}"
                shift
                ;;
            -t|--threads)
                _require_arg_value "$1" "$#" || return 1
                THREADS="$2"
                shift 2
                ;;
            --threads=*)
                THREADS="${1#*=}"
                shift
                ;;
            -e|--extensions)
                _require_arg_value "$1" "$#" || return 1
                EXTENSIONS="$2"
                shift 2
                ;;
            --extensions=*)
                EXTENSIONS="${1#*=}"
                shift
                ;;
            -o|--output)
                _require_arg_value "$1" "$#" || return 1
                OUTPUT_FILE="$2"
                shift 2
                ;;
            --output=*)
                OUTPUT_FILE="${1#*=}"
                shift
                ;;
            --format)
                _require_arg_value "$1" "$#" || return 1
                OUTPUT_FORMAT="$2"
                shift 2
                ;;
            --format=*)
                OUTPUT_FORMAT="${1#*=}"
                shift
                ;;
            -x|--exclude)
                _require_arg_value "$1" "$#" || return 1
                EXCLUDE_CODES="$2"
                shift 2
                ;;
            --exclude=*)
                EXCLUDE_CODES="${1#*=}"
                shift
                ;;
            -mc|--match-codes)
                _require_arg_value "$1" "$#" || return 1
                MATCH_CODES="$2"
                shift 2
                ;;
            -mc=*|--match-codes=*)
                MATCH_CODES="${1#*=}"
                shift
                ;;
            --timeout)
                _require_arg_value "$1" "$#" || return 1
                TIMEOUT="$2"
                shift 2
                ;;
            --timeout=*)
                TIMEOUT="${1#*=}"
                shift
                ;;
            --connect-timeout)
                _require_arg_value "$1" "$#" || return 1
                CONNECT_TIMEOUT="$2"
                shift 2
                ;;
            --connect-timeout=*)
                CONNECT_TIMEOUT="${1#*=}"
                shift
                ;;
            -r|--recursive)
                RECURSIVE=1
                shift
                ;;
            --depth)
                _require_arg_value "$1" "$#" || return 1
                MAX_DEPTH="$2"
                shift 2
                ;;
            --depth=*)
                MAX_DEPTH="${1#*=}"
                shift
                ;;
            --delay)
                _require_arg_value "$1" "$#" || return 1
                DELAY="$2"
                shift 2
                ;;
            --delay=*)
                DELAY="${1#*=}"
                shift
                ;;
            --user-agent)
                _require_arg_value "$1" "$#" || return 1
                USER_AGENT="$2"
                shift 2
                ;;
            --user-agent=*)
                USER_AGENT="${1#*=}"
                shift
                ;;
            -k|--insecure)
                INSECURE=1
                shift
                ;;
            -v|--verbose)
                VERBOSE=1
                shift
                ;;
            -q|--quiet)
                QUIET=1
                shift
                ;;
            --)
                shift
                break
                ;;
            -*)
                log_error "Unknown option: $1"
                return 1
                ;;
            *)
                log_error "Unexpected positional argument: $1"
                return 1
                ;;
        esac
    done

    return 0
}

# Validate positive integer (>= min), safely handling leading zeros (base-10)
_is_valid_int() {
    local val="$1"
    local min="${2:-0}"
    [[ "$val" =~ ^[0-9]+$ ]] && [[ "$((10#$val))" -ge "$min" ]]
}

# Validate non-negative number (integer or decimal)
_is_valid_number() {
    local val="$1"
    [[ "$val" =~ ^[0-9]+(\.[0-9]+)?$ ]]
}

# Validate URL syntax (http/https + host + optional port/path)
validate_url() {
    local url="$1"
    if [[ -z "$url" ]]; then
        log_error "Target URL (-u, --url) is required."
        return 1
    fi

    # Accept IPv4/domain or bracketed IPv6 with optional port and path
    if [[ ! "$url" =~ ^https?://([A-Za-z0-9._-]+|\[[0-9a-fA-F:]+\])(:[0-9]{1,5})?(/.*)?$ ]]; then
        log_error "Invalid target URL: '$url' (must start with http:// or https:// and include a valid host)."
        return 1
    fi

    # Validate port range if explicitly present
    if [[ "$url" =~ ^https?://([^/:]+|\[[0-9a-fA-F:]+\]):([0-9]+)(/.*)?$ ]]; then
        local port="${BASH_REMATCH[2]}"
        if [[ "$port" -lt 1 || "$port" -gt 65535 ]]; then
            log_error "Invalid port number in URL: $port"
            return 1
        fi
    fi

    return 0
}

# Validate comma-separated 3-digit HTTP status codes
validate_status_codes() {
    local list="$1"
    local label="$2"
    [[ -z "$list" ]] && return 0

    local cleaned="${list// /}"
    if [[ ! "$cleaned" =~ ^[0-9]{3}(,[0-9]{3})*$ ]]; then
        log_error "Invalid HTTP status code list for $label: '$list' (expected comma-separated 3-digit codes, e.g. 200,301,403)."
        return 1
    fi
    return 0
}

validate_arguments() {
    [[ -n "$ACTION_EXIT" ]] && return 0

    validate_url "$TARGET_URL" || return 1
    # Normalize trailing slashes on base target URL
    while [[ "$TARGET_URL" == */ ]]; do
        TARGET_URL="${TARGET_URL%/}"
    done

    if [[ -z "$WORDLIST" ]]; then
        log_error "Wordlist (-w, --wordlist) is required."
        return 1
    fi

    if declare -F validate_wordlist >/dev/null 2>&1; then
        validate_wordlist "$WORDLIST" || return 1
    else
        if [[ ! -f "$WORDLIST" || ! -r "$WORDLIST" ]]; then
            log_error "Wordlist not found or unreadable: '$WORDLIST'"
            return 1
        fi
    fi

    if ! _is_valid_int "$THREADS" 1 || [[ "$((10#$THREADS))" -gt 200 ]]; then
        log_error "Invalid thread count '$THREADS': must be an integer between 1 and 200."
        return 1
    fi
    THREADS=$((10#$THREADS))

    if ! _is_valid_number "$TIMEOUT" || ! awk -v t="$TIMEOUT" 'BEGIN { exit (t > 0 ? 0 : 1) }' ; then
        log_error "Invalid --timeout '$TIMEOUT': must be a positive number > 0."
        return 1
    fi

    if ! _is_valid_number "$CONNECT_TIMEOUT" || ! awk -v c="$CONNECT_TIMEOUT" 'BEGIN { exit (c > 0 ? 0 : 1) }' ; then
        log_error "Invalid --connect-timeout '$CONNECT_TIMEOUT': must be a positive number > 0."
        return 1
    fi

    # Ensure connect timeout does not exceed max timeout
    if awk -v c="$CONNECT_TIMEOUT" -v t="$TIMEOUT" 'BEGIN { exit (c > t ? 0 : 1) }'; then
        CONNECT_TIMEOUT="$TIMEOUT"
    fi

    if ! _is_valid_int "$MAX_DEPTH" 0; then
        log_error "Invalid --depth '$MAX_DEPTH': must be a non-negative integer."
        return 1
    fi
    MAX_DEPTH=$((10#$MAX_DEPTH))

    if ! _is_valid_number "$DELAY"; then
        log_error "Invalid --delay '$DELAY': must be a non-negative number (e.g. 0 or 0.2)."
        return 1
    fi

    if [[ -z "$USER_AGENT" ]]; then
        log_error "User-Agent (--user-agent) cannot be empty."
        return 1
    fi

    if [[ -n "$EXTENSIONS" ]]; then
        local ext_clean="${EXTENSIONS// /}"
        ext_clean="${ext_clean//./}"
        if [[ ! "$ext_clean" =~ ^[A-Za-z0-9_-]+(,[A-Za-z0-9_-]+)*$ ]]; then
            log_error "Invalid extensions list: '$EXTENSIONS' (expected e.g. php,html,txt)."
            return 1
        fi
        EXTENSIONS="$ext_clean"
    fi

    validate_status_codes "$EXCLUDE_CODES" "--exclude" || return 1
    EXCLUDE_CODES="${EXCLUDE_CODES// /}"

    validate_status_codes "$MATCH_CODES" "--match-codes" || return 1
    MATCH_CODES="${MATCH_CODES// /}"

    if [[ -n "$OUTPUT_FORMAT" ]]; then
        OUTPUT_FORMAT="$(printf '%s' "$OUTPUT_FORMAT" | tr '[:upper:]' '[:lower:]')"
        case "$OUTPUT_FORMAT" in
            txt|csv|json) ;;
            *)
                log_error "Unsupported output format '$OUTPUT_FORMAT' (supported: txt, csv, json)."
                return 1
                ;;
        esac
    elif [[ -n "$OUTPUT_FILE" ]]; then
        case "${OUTPUT_FILE,,}" in
            *.json) OUTPUT_FORMAT="json" ;;
            *.csv)  OUTPUT_FORMAT="csv" ;;
            *.txt)  OUTPUT_FORMAT="txt" ;;
            *)      OUTPUT_FORMAT="txt" ;;
        esac
    fi

    if [[ -n "$OUTPUT_FILE" ]]; then
        local out_dir
        out_dir="$(dirname "$OUTPUT_FILE")"
        if [[ ! -d "$out_dir" ]]; then
            if ! mkdir -p "$out_dir" 2>/dev/null; then
                log_error "Cannot create output directory: '$out_dir'"
                return 1
            fi
        fi
        if [[ ! -w "$out_dir" ]]; then
            log_error "Output directory is not writable: '$out_dir'"
            return 1
        fi
        if [[ -d "$OUTPUT_FILE" ]]; then
            log_error "Output path is a directory, expected a file: '$OUTPUT_FILE'"
            return 1
        fi
    fi

    return 0
}
