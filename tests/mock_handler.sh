#!/usr/bin/env bash
# ==============================================================================
# DirPhantom Test Suite - Pure Bash Mock HTTP Handler (invoked by socat)
# ==============================================================================

set -u

# Read HTTP request line (discard unused HTTP version field)
IFS=$' \t\r\n' read -r method raw_path _ || exit 0
path="${raw_path%%\?*}"

user_agent=""
while IFS= read -r line; do
    line="${line%$'\r'}"
    [[ -z "$line" ]] && break
    if [[ "${line,,}" == user-agent:* ]]; then
        user_agent="${line#*:}"
        user_agent="${user_agent# }"
    fi
done

# Optional request logging for test assertions
if [[ -n "${MOCK_LOG_FILE:-}" ]]; then
    printf '%s\t%s\t%s\n' "$(date +%s.%N 2>/dev/null || date +%s)" "$method" "$raw_path" >> "$MOCK_LOG_FILE"
fi

send_response() {
    local code="$1"
    local reason="$2"
    local body="$3"
    local extra_header="${4:-}"
    local len="${#body}"

    printf 'HTTP/1.1 %s %s\r\n' "$code" "$reason"
    printf 'Content-Type: text/plain\r\n'
    printf 'Content-Length: %s\r\n' "$len"
    if [[ -n "$extra_header" ]]; then
        printf '%s\r\n' "$extra_header"
    fi
    printf 'Connection: close\r\n\r\n'
    printf '%s' "$body"
}

case "$path" in
    "/"|"/index.html")
        send_response 200 "OK" "Welcome to MockServer"
        ;;
    "/robots.txt")
        send_response 200 "OK" "User-agent: *\nDisallow: /admin"
        ;;
    "/login.php")
        send_response 200 "OK" "Login Page"
        ;;
    "/notes.txt")
        send_response 200 "OK" "Notes file"
        ;;
    "/admin")
        send_response 301 "Moved Permanently" "Redirecting to /admin/" "Location: /admin/"
        ;;
    "/admin/")
        send_response 200 "OK" "Admin Index"
        ;;
    "/admin/panel.php")
        send_response 200 "OK" "Admin Panel PHP"
        ;;
    "/admin/users")
        send_response 200 "OK" "Users Directory"
        ;;
    "/admin/users/")
        send_response 200 "OK" "Users Index"
        ;;
    "/admin/users/deep")
        send_response 200 "OK" "Deep Level 2"
        ;;
    "/admin/users/deep/")
        send_response 200 "OK" "Deep Level 2 Index"
        ;;
    "/admin/users/deep/treasure.txt")
        send_response 200 "OK" "Level 3 Secret"
        ;;
    "/secret")
        send_response 403 "Forbidden" "Access Denied"
        ;;
    "/private")
        send_response 401 "Unauthorized" "Auth Required"
        ;;
    "/redirect-ext")
        send_response 302 "Found" "External Redirect" "Location: https://external.example.org/login"
        ;;
    "/quote-redir")
        send_response 302 "Found" "Escaped Redirect" 'Location: /search?q="a,b"&x=1'
        ;;
    "/ua-check")
        if [[ "$user_agent" == "CustomAgent/9.9" ]]; then
            send_response 200 "OK" "UA Accepted"
        else
            send_response 403 "Forbidden" "UA Rejected"
        fi
        ;;
    "/slow")
        sleep 1.5
        send_response 200 "OK" "Slow Response"
        ;;
    "/conctest1"|"/conctest2"|"/conctest3"|"/conctest4")
        sleep 0.4
        send_response 200 "OK" "Concurrent OK"
        ;;
    *)
        send_response 404 "Not Found" "Not Found"
        ;;
esac
