#!/usr/bin/env bash
# ==============================================================================
# DirPhantom - Curl-Based HTTP Engine
# ==============================================================================

[[ -n "${_DIRPHANTOM_HTTP_LOADED:-}" ]] && return 0
_DIRPHANTOM_HTTP_LOADED=1

# Perform an HTTP GET probe using curl without following redirects.
# Outputs tab-separated record on stdout:
#   <status_code>\t<size_bytes>\t<time_seconds>\t<redirect_url>
# On curl transport failure or status 000, outputs:
#   ERR\t0\t0\t<error_message>
# and returns non-zero (no fake HTTP responses are ever generated).
http_probe() {
    local url="$1"
    local max_time="${2:-10}"
    local connect_timeout="${3:-5}"
    local user_agent="${4:-DirPhantom/1.0.0}"
    local insecure="${5:-0}"

    local -a curl_args=(
        -sS
        -g
        -o /dev/null
        --connect-timeout "$connect_timeout"
        --max-time "$max_time"
        -A "$user_agent"
        --path-as-is
        -w '%{http_code}\t%{size_download}\t%{time_total}\t%{redirect_url}'
    )

    if [[ "$insecure" -eq 1 ]]; then
        curl_args+=(-k)
    fi

    local raw_out err_file err_msg rc
    err_file=""
    if [[ -n "${WORK_DIR:-}" && -d "${WORK_DIR:-}" ]]; then
        err_file="$(mktemp "${WORK_DIR}/curl_err.XXXXXX")"
    else
        err_file="$(mktemp)"
    fi

    raw_out="$(curl "${curl_args[@]}" "$url" 2>"$err_file")"
    rc=$?

    if [[ "$rc" -ne 0 ]]; then
        err_msg="$(LC_ALL=C tr '\r\n' '  ' < "$err_file" | LC_ALL=C sed 's/[[:space:]]\+/ /g; s/^ //; s/ $//')"
        rm -f "$err_file"
        [[ -z "$err_msg" ]] && err_msg="curl exited with code $rc"
        printf 'ERR\t0\t0\t%s\n' "$err_msg"
        return "$rc"
    fi
    rm -f "$err_file"

    local status size time_total redirect_url
    IFS=$'\t' read -r status size time_total redirect_url <<< "$raw_out"

    if [[ -z "$status" || "$status" == "000" || ! "$status" =~ ^[0-9]{3}$ ]]; then
        printf 'ERR\t0\t0\tNo valid HTTP response (status=%s)\n' "${status:-empty}"
        return 1
    fi

    # Normalize empty or malformed numeric fields defensively
    [[ "$size" =~ ^[0-9]+$ ]] || size=0
    [[ "$time_total" =~ ^[0-9]+([.,][0-9]+)?$ ]] || time_total="0.000"
    time_total="${time_total/,/.}"

    # Strip control/tab/newline characters from redirect URL if any
    redirect_url="${redirect_url//$'\t'/ }"
    redirect_url="${redirect_url//$'\r'/}"
    redirect_url="${redirect_url//$'\n'/}"

    printf '%s\t%s\t%s\t%s\n' "$status" "$size" "$time_total" "$redirect_url"
    return 0
}
