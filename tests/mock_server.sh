#!/usr/bin/env bash
# ==============================================================================
# DirPhantom Test Suite - Mock HTTP Server Lifecycle Helpers
# ==============================================================================

MOCK_PID=""
MOCK_PORT=""
MOCK_DIR=""

_kill_mock_tree() {
    local pid="$1"
    local child
    if [[ -d "/proc/$pid" ]]; then
        local children=""
        if [[ -r "/proc/$pid/task/$pid/children" ]]; then
            children="$(cat "/proc/$pid/task/$pid/children" 2>/dev/null || true)"
        elif command -v ps >/dev/null 2>&1; then
            children="$(ps -o pid= --ppid "$pid" 2>/dev/null || true)"
        fi
        for child in $children; do
            _kill_mock_tree "$child"
        done
        kill -TERM "$pid" 2>/dev/null || true
    fi
}

start_mock_server() {
    if ! command -v socat >/dev/null 2>&1; then
        printf 'Error: socat is required to run the local mock HTTP server.\n' >&2
        return 1
    fi
    if ! command -v curl >/dev/null 2>&1; then
        printf 'Error: curl is required to probe mock HTTP server readiness.\n' >&2
        return 1
    fi

    local handler_path
    handler_path="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/mock_handler.sh"
    if [[ ! -x "$handler_path" ]]; then
        printf 'Error: mock handler is missing or not executable: %s\n' "$handler_path" >&2
        return 1
    fi

    MOCK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dirphantom_mock.XXXXXX")" || {
        printf 'Error: failed to create temporary directory for mock server.\n' >&2
        return 1
    }
    export MOCK_LOG_FILE="${MOCK_DIR}/requests.log"
    local socat_err="${MOCK_DIR}/socat.err"
    : > "$MOCK_LOG_FILE"

    # Pick an available ephemeral port in 18420-18499
    local port candidate last_err=""
    for candidate in $(seq 18420 18499); do
        if ! curl -s --connect-timeout 0.2 "http://127.0.0.1:${candidate}/" >/dev/null 2>&1; then
            port="$candidate"
            : > "$socat_err"
            socat "TCP-LISTEN:${port},bind=127.0.0.1,reuseaddr,fork" "EXEC:${handler_path}" >/dev/null 2>"$socat_err" &
            MOCK_PID=$!

            # Bounded readiness wait (max 25 * 0.05s = 1.25s)
            local tries=0
            while [[ "$tries" -lt 25 ]]; do
                if ! kill -0 "$MOCK_PID" 2>/dev/null; then
                    last_err="$(tr '\r\n' ' ' < "$socat_err" 2>/dev/null || true)"
                    break
                fi
                if curl -s -o /dev/null --connect-timeout 0.2 "http://127.0.0.1:${port}/" 2>/dev/null; then
                    MOCK_PORT="$port"
                    : > "$MOCK_LOG_FILE"
                    return 0
                fi
                sleep 0.05
                tries=$((tries + 1))
            done

            _kill_mock_tree "$MOCK_PID"
            wait "$MOCK_PID" 2>/dev/null || true
            MOCK_PID=""
        fi
    done

    printf 'Failed to start mock HTTP server%s\n' "${last_err:+: $last_err}" >&2
    stop_mock_server
    return 1
}

stop_mock_server() {
    if [[ -n "${MOCK_PID:-}" ]]; then
        _kill_mock_tree "$MOCK_PID"
        wait "$MOCK_PID" 2>/dev/null || true
        MOCK_PID=""
    fi
    MOCK_PORT=""
    if [[ -n "${MOCK_DIR:-}" && -d "${MOCK_DIR:-}" ]]; then
        rm -rf "$MOCK_DIR"
        MOCK_DIR=""
    fi
}
