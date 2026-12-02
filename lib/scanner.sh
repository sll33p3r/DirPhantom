#!/usr/bin/env bash
# ==============================================================================
# DirPhantom - Concurrent Scanner, Rate Limiter & Recursive Discovery Engine
# ==============================================================================

[[ -n "${_DIRPHANTOM_SCANNER_LOADED:-}" ]] && return 0
_DIRPHANTOM_SCANNER_LOADED=1

# Global scan state variables (initialized per scan)
WORK_DIR=""
STOP_SCAN=0
INTERRUPTED=0
SCAN_START_EPOCH=""
TOTAL_REQUESTS=0
DISCOVERED_COUNT=0
DIR_COUNT=0
ERROR_COUNT=0
_LOCK_SEQ=0
declare -A _HELD_LOCK_TOKENS=()

# Acquire a single-use reaper lock via atomic ln -T (recovers dead reapers safely)
_acquire_reap_lock() {
    local reap_file="$1"
    local self_pid="${BASHPID:-$$}"
    local reap_stage="${reap_file}.stage.${self_pid}"
    local reap_token="${self_pid}.reap.${RANDOM}"

    printf '%s %s\n' "$self_pid" "$reap_token" > "$reap_stage" 2>/dev/null || return 1

    if ln -T "$reap_stage" "$reap_file" 2>/dev/null; then
        rm -f "$reap_stage" 2>/dev/null || true
        _HELD_LOCK_TOKENS["$reap_file"]="$reap_token"
        return 0
    fi

    # Recover only if an existing reaper is a valid regular file whose PID is dead.
    # Never classify empty or malformed reaper metadata as stale.
    if [[ -f "$reap_file" && ! -L "$reap_file" ]]; then
        local rpid="" rtok=""
        { IFS=' ' read -r rpid rtok _ < "$reap_file"; } 2>/dev/null || true
        if [[ "$rpid" =~ ^[0-9]+$ && -n "$rtok" ]] && ! kill -0 "$rpid" 2>/dev/null; then
            local tie_file="${reap_file}.tie"
            if ln -T "$reap_stage" "$tie_file" 2>/dev/null; then
                local vpid="" vtok=""
                if [[ -f "$reap_file" && ! -L "$reap_file" ]]; then
                    { IFS=' ' read -r vpid vtok _ < "$reap_file"; } 2>/dev/null || true
                    if [[ "$vpid" == "$rpid" && "$vtok" == "$rtok" ]] && ! kill -0 "$vpid" 2>/dev/null; then
                        rm -f "$reap_file" 2>/dev/null || true
                        if ln -T "$reap_stage" "$reap_file" 2>/dev/null; then
                            rm -f "$tie_file" "$reap_stage" 2>/dev/null || true
                            _HELD_LOCK_TOKENS["$reap_file"]="$reap_token"
                            return 0
                        fi
                    fi
                fi
                rm -f "$tie_file" 2>/dev/null || true
            elif [[ -f "$tie_file" && ! -L "$tie_file" ]]; then
                # Recover abandoned tie-breaker if its owner process is dead
                local tpid="" ttok=""
                { IFS=' ' read -r tpid ttok _ < "$tie_file"; } 2>/dev/null || true
                if [[ "$tpid" =~ ^[0-9]+$ && -n "$ttok" ]] && ! kill -0 "$tpid" 2>/dev/null; then
                    rm -f "$tie_file" 2>/dev/null || true
                fi
            fi
        fi
    fi

    rm -f "$reap_stage" 2>/dev/null || true
    return 1
}

# Acquire lock atomically using stage-then-hardlink (ln -T).
# Owner PID and unique token are written to the private stage file BEFORE
# ln -T creates lock_file, making creation and ownership recording atomic.
# Empty or malformed locks are never classified as stale (no grace-period heuristics).
_acquire_lock() {
    local lock_file="$1"
    local reap_file="${lock_file}.reap"
    local check_interval="${LOCK_STALE_CHECK_INTERVAL:-20}"
    local self_pid="${BASHPID:-$$}"
    local stage_file="${lock_file}.stage.${self_pid}"
    local spins=0
    local owner_pid="" owner_tok=""

    _LOCK_SEQ=$((_LOCK_SEQ + 1))
    local token="${self_pid}.${_LOCK_SEQ}.${RANDOM}"
    printf '%s %s\n' "$self_pid" "$token" > "$stage_file" 2>/dev/null || return 1

    while ! ln -T "$stage_file" "$lock_file" 2>/dev/null; do
        if [[ "$STOP_SCAN" -eq 1 ]] || { [[ -n "${WORK_DIR:-}" && -f "${WORK_DIR}/stop" ]]; }; then
            rm -f "$stage_file" 2>/dev/null || true
            return 1
        fi

        spins=$((spins + 1))

        if [[ "$spins" -ge "$check_interval" ]]; then
            spins=0
            owner_pid=""
            owner_tok=""

            # Only consider stale recovery for regular, non-symlink lock files with
            # complete valid metadata ("<numeric_pid> <nonempty_token>") whose PID is dead.
            # Empty, malformed, directory, or symlink locks are never removed.
            if [[ -f "$lock_file" && ! -L "$lock_file" ]]; then
                { IFS=' ' read -r owner_pid owner_tok _ < "$lock_file"; } 2>/dev/null || true
                if [[ "$owner_pid" =~ ^[0-9]+$ && -n "$owner_tok" ]] && ! kill -0 "$owner_pid" 2>/dev/null; then
                    if _acquire_reap_lock "$reap_file"; then
                        if [[ -f "$lock_file" && ! -L "$lock_file" ]]; then
                            local verify_pid="" verify_tok=""
                            { IFS=' ' read -r verify_pid verify_tok _ < "$lock_file"; } 2>/dev/null || true
                            if [[ "$verify_pid" == "$owner_pid" && "$verify_tok" == "$owner_tok" ]] && ! kill -0 "$verify_pid" 2>/dev/null; then
                                rm -f "$lock_file" 2>/dev/null || true
                            fi
                        fi
                        _release_lock "$reap_file" >/dev/null 2>&1 || true
                        continue
                    fi
                fi
            elif [[ ! -e "$lock_file" ]]; then
                continue
            fi
        fi

        sleep 0.005
    done

    rm -f "$stage_file" 2>/dev/null || true
    _HELD_LOCK_TOKENS["$lock_file"]="$token"
    return 0
}

# Release lock only after verifying the calling process owns it (PID + token)
_release_lock() {
    local lock_file="$1"
    local self_pid="${BASHPID:-$$}"
    local owner_pid="" owner_tok=""

    [[ -f "$lock_file" && ! -L "$lock_file" ]] || return 1
    { IFS=' ' read -r owner_pid owner_tok _ < "$lock_file"; } 2>/dev/null || return 1

    if [[ "$owner_pid" != "$self_pid" ]]; then
        return 1
    fi

    if [[ -n "${_HELD_LOCK_TOKENS[$lock_file]:-}" && "$owner_tok" != "${_HELD_LOCK_TOKENS[$lock_file]}" ]]; then
        return 1
    fi

    rm -f "$lock_file" 2>/dev/null || return 1
    unset '_HELD_LOCK_TOKENS[$lock_file]' 2>/dev/null || true
    return 0
}

# Extract scheme://host[:port] origin from URL
_url_origin() {
    local url="$1"
    if [[ "$url" =~ ^(https?://[^/]+) ]]; then
        printf '%s' "${BASH_REMATCH[1]}"
    fi
}

# Check if a path segment looks like a directory (ends with / or has no file extension)
_looks_like_directory_path() {
    local rel_path="$1"
    [[ "$rel_path" == */ ]] && return 0
    local last_seg="${rel_path##*/}"
    # Hidden dotfile like .env or .git vs file.ext: treat .git as dir candidate?
    # Treat paths with no dot (or trailing slash) as directory candidates.
    [[ "$last_seg" != *.* ]]
}

# Kill a worker PID and any child processes (such as curl) cleanly
_terminate_pid_tree() {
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
            _terminate_pid_tree "$child"
        done
        kill -TERM "$pid" 2>/dev/null || true
    fi
}

# Clean up temporary workspace, background jobs, and terminal cursor
scanner_cleanup() {
    STOP_SCAN=1
    if [[ -n "${WORK_DIR:-}" && -d "${WORK_DIR:-}" ]]; then
        touch "${WORK_DIR}/stop" 2>/dev/null || true
    fi

    # Terminate any remaining tracked worker processes
    if [[ -n "${WORK_DIR:-}" && -d "${WORK_DIR}/pids" ]]; then
        local pidfile pid
        for pidfile in "${WORK_DIR}/pids"/*; do
            [[ -e "$pidfile" ]] || continue
            pid="${pidfile##*/}"
            _terminate_pid_tree "$pid"
        done
    fi

    # Also terminate any remaining background jobs of this shell
    local jpid
    for jpid in $(jobs -p 2>/dev/null || true); do
        _terminate_pid_tree "$jpid"
    done

    wait 2>/dev/null || true

    # Close semaphore FD 3 and stream FD 4 if open (braced so stderr is not redirected)
    { exec 3>&-; } 2>/dev/null || true
    { exec 4<&-; } 2>/dev/null || true

    if [[ -n "${WORK_DIR:-}" && -d "${WORK_DIR:-}" ]]; then
        rm -rf "$WORK_DIR"
    fi

    ui_show_cursor
}

# Signal handler for SIGINT / SIGTERM
scanner_on_interrupt() {
    INTERRUPTED=1
    STOP_SCAN=1
    if [[ -n "${WORK_DIR:-}" && -d "${WORK_DIR:-}" ]]; then
        touch "${WORK_DIR}/stop" 2>/dev/null || true
        if [[ -d "${WORK_DIR}/pids" ]]; then
            local pidfile pid
            for pidfile in "${WORK_DIR}/pids"/*; do
                [[ -e "$pidfile" ]] || continue
                pid="${pidfile##*/}"
                _terminate_pid_tree "$pid"
            done
        fi
    fi
    # Unblock semaphore reader if waiting on FD 3
    printf '\n' >&3 2>/dev/null || true
    clear_progress_line
    printf '\n' >&2
    log_warn "Interrupt received (CTRL+C). Stopping active workers and cleaning up..."
}

# Format elapsed seconds (float) nicely
_elapsed_since() {
    local start_ts="$1"
    local now_ts
    now_ts="$(date +%s.%N 2>/dev/null || date +%s)"
    awk -v s="$start_ts" -v n="$now_ts" 'BEGIN { d = n - s; if (d < 0) d = 0; printf "%.2f", d }'
}

# Render live progress line (interactive terminal or periodic non-TTY update)
_print_progress() {
    local completed="$1"
    local total="$2"
    local found="$3"
    local dirs="$4"
    local depth="$5"
    local start_ts="$6"

    [[ "${QUIET:-0}" -eq 1 ]] && return 0

    local pct=0
    if [[ "$total" -gt 0 ]]; then
        pct=$(( (completed * 100) / total ))
        [[ "$pct" -gt 100 ]] && pct=100
    fi

    local elapsed
    elapsed="$(_elapsed_since "$start_ts")"

    if [[ -t 1 ]]; then
        if _acquire_lock "${WORK_DIR}/out.lock"; then
            printf '\r\033[K%s[Depth %d]%s Progress: %s%d/%d%s (%d%%) | Found: %s%d%s | Dirs: %s%d%s | Elapsed: %ss' \
                "${C_CYAN}" "$depth" "${C_RESET}" \
                "${C_WHITE}${C_BOLD}" "$completed" "$total" "${C_RESET}" "$pct" \
                "${C_GREEN}${C_BOLD}" "$found" "${C_RESET}" \
                "${C_BLUE}${C_BOLD}" "$dirs" "${C_RESET}" \
                "$elapsed"
            _release_lock "${WORK_DIR}/out.lock"
        fi
    else
        if _acquire_lock "${WORK_DIR}/out.lock"; then
            printf '[Depth %d] Progress: %d/%d (%d%%) | Found: %d | Dirs: %d | Elapsed: %ss\n' \
                "$depth" "$completed" "$total" "$pct" "$found" "$dirs" "$elapsed"
            _release_lock "${WORK_DIR}/out.lock"
        fi
    fi
}

# Execute a single target probe inside a worker subshell
_run_worker() {
    local full_url="$1"
    local rel_path="$2"
    local depth="$3"
    local target_origin="$4"

    if [[ -f "${WORK_DIR}/stop" ]]; then
        return 0
    fi

    local probe_out rc
    probe_out="$(http_probe "$full_url" "$TIMEOUT" "$CONNECT_TIMEOUT" "$USER_AGENT" "$INSECURE")"
    rc=$?

    if [[ -f "${WORK_DIR}/stop" ]]; then
        return 0
    fi

    printf '1\n' >> "${WORK_DIR}/done.log"

    if [[ "$rc" -ne 0 ]]; then
        local _err_tag _s _t err_msg
        IFS=$'\t' read -r _err_tag _s _t err_msg <<< "$probe_out"
        printf '1\n' >> "${WORK_DIR}/err.log"
        if [[ "${VERBOSE:-0}" -eq 1 && "${QUIET:-0}" -eq 0 ]]; then
            if _acquire_lock "${WORK_DIR}/out.lock"; then
                clear_progress_line
                printf '%s[ERR]%s %-45s (%s)\n' "${C_RED}" "${C_RESET}" "$full_url" "$err_msg" >&2
                _release_lock "${WORK_DIR}/out.lock"
            fi
        fi
        return 0
    fi

    local status size time_s redir
    IFS=$'\t' read -r status size time_s redir <<< "$probe_out"

    if should_record_status "$status" "$MATCH_CODES" "$EXCLUDE_CODES"; then
        local is_dir=0
        local queue_dir=""

        # Check recursive directory candidacy
        if [[ "$RECURSIVE" -eq 1 && "$depth" -lt "$MAX_DEPTH" ]]; then
            case "$status" in
                301|302|303|307|308)
                    if [[ -n "$redir" && "$redir" == */ ]]; then
                        local redir_origin
                        redir_origin="$(_url_origin "$redir")"
                        if [[ "$redir_origin" == "$target_origin" ]]; then
                            is_dir=1
                            queue_dir="${redir%/}/"
                        fi
                    fi
                    ;;
                200|204|401|403)
                    if _looks_like_directory_path "$rel_path"; then
                        is_dir=1
                        queue_dir="${full_url%/}/"
                    fi
                    ;;
            esac
        elif [[ "$status" =~ ^30[12378]$ && -n "$redir" && "$redir" == */ ]]; then
            is_dir=1
        elif [[ "$status" == "200" || "$status" == "403" ]] && _looks_like_directory_path "$rel_path"; then
            is_dir=1
        fi

        if _acquire_lock "${WORK_DIR}/out.lock"; then
            printf '%s\t%s\t%s\t%s\t%s\n' "$status" "$size" "$time_s" "$full_url" "$redir" >> "${WORK_DIR}/results.tsv"
            if [[ "$is_dir" -eq 1 ]]; then
                printf '1\n' >> "${WORK_DIR}/dirs.log"
                if [[ -n "$queue_dir" ]]; then
                    printf '%s\n' "$queue_dir" >> "${WORK_DIR}/next_dirs.txt"
                fi
            fi

            clear_progress_line
            local scolor redir_note=""
            scolor="$(status_color "$status")"
            if [[ -n "$redir" ]]; then
                redir_note=" ${C_GRAY}->${C_RESET} ${C_CYAN}${redir}${C_RESET}"
            fi

            if [[ "${QUIET:-0}" -eq 1 ]]; then
                printf '[%s] %s (%sB, %ss)%s\n' "$status" "$full_url" "$size" "$time_s" "${redir:+ -> $redir}"
            else
                printf '  %s[%s]%s %-48s %sSize:%s %-7s %sTime:%s %ss%b\n' \
                    "$scolor" "$status" "${C_RESET}" \
                    "$full_url" \
                    "${C_GRAY}" "${C_RESET}" "${size}B" \
                    "${C_GRAY}" "${C_RESET}" "$time_s" \
                    "$redir_note"
            fi
            _release_lock "${WORK_DIR}/out.lock"
        fi
    elif [[ "${VERBOSE:-0}" -eq 1 && "${QUIET:-0}" -eq 0 ]]; then
        if _acquire_lock "${WORK_DIR}/out.lock"; then
            clear_progress_line
            local scolor
            scolor="$(status_color "$status")"
            printf '  %s[%s]%s %-48s %s(filtered, %sB, %ss)%s\n' \
                "$scolor" "$status" "${C_RESET}" "$full_url" "${C_GRAY}" "$size" "$time_s" "${C_RESET}"
            _release_lock "${WORK_DIR}/out.lock"
        fi
    fi

    return 0
}

# Run a single directory pass over targets_file (or live stream) at given depth
_scan_directory_level() {
    local base_url="$1"
    local depth="$2"
    local targets_file="$3"
    local total_per_dir="$4"
    local target_origin="$5"
    local stream_mode="${6:-0}"

    base_url="${base_url%/}"

    if [[ "${QUIET:-0}" -eq 0 ]]; then
        clear_progress_line
        log_info "Scanning ${C_WHITE}${C_BOLD}${base_url}/${C_RESET} (depth: ${depth}/${MAX_DEPTH}, targets: ${total_per_dir})"
    fi

    : > "${WORK_DIR}/done.log"
    : > "${WORK_DIR}/next_dirs.txt"

    local dispatched=0
    local rel_path full_url
    local has_delay=0
    if awk -v d="$DELAY" 'BEGIN { exit (d > 0 ? 0 : 1) }'; then
        has_delay=1
    fi

    # Choose live streaming FD 4 for huge wordlists, or pre-built targets file for smaller ones
    if [[ "$stream_mode" -eq 1 ]]; then
        exec 4< <(generate_target_paths "$WORDLIST" "$EXTENSIONS")
    else
        exec 4< "$targets_file"
    fi

    while IFS= read -r rel_path <&4 || [[ -n "$rel_path" ]]; do
        [[ "$STOP_SCAN" -eq 1 || -f "${WORK_DIR}/stop" ]] && break
        [[ -z "$rel_path" ]] && continue

        # Acquire worker slot from semaphore FD 3
        if ! read -r -u 3; then
            break
        fi

        if [[ "$STOP_SCAN" -eq 1 || -f "${WORK_DIR}/stop" ]]; then
            printf '\n' >&3 2>/dev/null || true
            break
        fi

        # Synchronized rate limiting between dispatches
        if [[ "$has_delay" -eq 1 && "$dispatched" -gt 0 ]]; then
            sleep "$DELAY" || true
            if [[ "$STOP_SCAN" -eq 1 || -f "${WORK_DIR}/stop" ]]; then
                printf '\n' >&3 2>/dev/null || true
                break
            fi
        fi

        full_url="${base_url}/${rel_path}"
        dispatched=$((dispatched + 1))

        (
            mypid="${BASHPID:-}"
            if [[ -z "$mypid" && -r /proc/self/stat ]]; then
                read -r mypid _ < /proc/self/stat
            fi

            _worker_cleanup() {
                if [[ -n "$mypid" ]]; then
                    rm -f "${WORK_DIR}/pids/${mypid}" "${WORK_DIR}/out.lock.stage.${mypid}" "${WORK_DIR}/out.lock.reap.stage.${mypid}" 2>/dev/null || true
                fi
                _release_lock "${WORK_DIR}/out.lock" >/dev/null 2>&1 || true
            }
            trap '_worker_cleanup; exit 130' INT TERM

            [[ -n "$mypid" ]] && : > "${WORK_DIR}/pids/${mypid}"

            _run_worker "$full_url" "$rel_path" "$depth" "$target_origin"

            _worker_cleanup
            trap - INT TERM
            printf '\n' >&3 2>/dev/null || true
        ) &

        # Refresh live progress on terminal
        if [[ "${QUIET:-0}" -eq 0 && "$STOP_SCAN" -eq 0 && ! -f "${WORK_DIR}/stop" ]]; then
            if [[ -t 1 && $((dispatched % 2)) -eq 0 ]] || [[ ! -t 1 && $((dispatched % 250)) -eq 0 ]]; then
                local done_now found_now dirs_now
                done_now="$(wc -l < "${WORK_DIR}/done.log" 2>/dev/null | tr -d '[:space:]')"
                found_now="$(wc -l < "${WORK_DIR}/results.tsv" 2>/dev/null | tr -d '[:space:]')"
                dirs_now="$(wc -l < "${WORK_DIR}/dirs.log" 2>/dev/null | tr -d '[:space:]')"
                _print_progress "${done_now:-0}" "$total_per_dir" "${found_now:-0}" "${dirs_now:-0}" "$depth" "$SCAN_START_EPOCH"
            fi
        fi
    done

    { exec 4<&-; } 2>/dev/null || true

    # Wait for all workers in this level to finish
    wait 2>/dev/null || true

    local level_done
    level_done="$(wc -l < "${WORK_DIR}/done.log" 2>/dev/null | tr -d '[:space:]')"
    TOTAL_REQUESTS=$((TOTAL_REQUESTS + ${level_done:-0}))

    clear_progress_line
}

# Main scan orchestrator
run_scan() {
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dirphantom.XXXXXX")"
    mkdir -p "${WORK_DIR}/pids"
    : > "${WORK_DIR}/results.tsv"
    : > "${WORK_DIR}/done.log"
    : > "${WORK_DIR}/err.log"
    : > "${WORK_DIR}/dirs.log"
    : > "${WORK_DIR}/next_dirs.txt"

    STOP_SCAN=0
    INTERRUPTED=0
    TOTAL_REQUESTS=0
    DISCOVERED_COUNT=0
    DIR_COUNT=0
    ERROR_COUNT=0

    trap scanner_on_interrupt INT TERM
    trap scanner_cleanup EXIT

    ui_hide_cursor

    # Use instant live streaming for large wordlists (>100k lines like rockyou.txt),
    # or pre-build exact deduplicated targets file for smaller wordlists.
    local targets_file="${WORK_DIR}/targets.txt"
    local raw_lines total_per_dir stream_mode=0
    raw_lines="$(LC_ALL=C wc -l < "$WORDLIST" | tr -d '[:space:]')"

    if [[ "${raw_lines:-0}" -gt 100000 ]]; then
        stream_mode=1
        local ext_mult=1
        if [[ -n "$EXTENSIONS" ]]; then
            local -a _ext_arr=()
            IFS=',' read -r -a _ext_arr <<< "$EXTENSIONS"
            ext_mult=$((1 + ${#_ext_arr[@]}))
        fi
        total_per_dir=$((raw_lines * ext_mult))
    else
        total_per_dir="$(prepare_targets_file "$WORDLIST" "$EXTENSIONS" "$targets_file")"
        if [[ -z "$total_per_dir" || "$total_per_dir" -eq 0 ]]; then
            log_error "No targets generated from wordlist '$WORDLIST'."
            return 1
        fi
    fi

    # Initialize FIFO semaphore on FD 3
    local sem_fifo="${WORK_DIR}/sem.fifo"
    mkfifo "$sem_fifo"
    exec 3<>"$sem_fifo"
    rm -f "$sem_fifo"
    local i
    for ((i = 0; i < THREADS; i++)); do
        printf '\n' >&3
    done

    SCAN_START_EPOCH="$(date +%s.%N 2>/dev/null || date +%s)"
    local target_origin
    target_origin="$(_url_origin "$TARGET_URL")"

    if [[ "${QUIET:-0}" -eq 0 ]]; then
        log_info "Target      : ${C_WHITE}${TARGET_URL}${C_RESET}"
        log_info "Wordlist    : ${C_WHITE}${WORDLIST}${C_RESET} (${total_per_dir} paths/level)"
        log_info "Threads     : ${C_WHITE}${THREADS}${C_RESET} | Timeout: ${TIMEOUT}s | Delay: ${DELAY}s"
        if [[ -n "$EXTENSIONS" ]]; then
            log_info "Extensions  : ${C_WHITE}${EXTENSIONS}${C_RESET}"
        fi
        if [[ -n "$MATCH_CODES" ]]; then
            log_info "Match Codes : ${C_WHITE}${MATCH_CODES}${C_RESET}"
        elif [[ -n "$EXCLUDE_CODES" ]]; then
            log_info "Exclude     : ${C_WHITE}${EXCLUDE_CODES}${C_RESET}"
        else
            log_info "Exclude     : ${C_WHITE}404 (default)${C_RESET}"
        fi
        if [[ "$RECURSIVE" -eq 1 ]]; then
            log_info "Recursive   : ${C_GREEN}enabled${C_RESET} (max depth: ${MAX_DEPTH})"
        fi
        print_divider
    fi

    # BFS recursion queue: parallel arrays for directory URL and its depth
    declare -a QUEUE_URLS=("${TARGET_URL%/}/")
    declare -a QUEUE_DEPTHS=(0)
    declare -A VISITED_DIRS=()
    VISITED_DIRS["${TARGET_URL%/}/"]=1

    local q_idx=0
    while [[ "$q_idx" -lt "${#QUEUE_URLS[@]}" ]]; do
        [[ "$STOP_SCAN" -eq 1 || -f "${WORK_DIR}/stop" ]] && break

        local cur_url="${QUEUE_URLS[$q_idx]}"
        local cur_depth="${QUEUE_DEPTHS[$q_idx]}"
        q_idx=$((q_idx + 1))

        _scan_directory_level "$cur_url" "$cur_depth" "$targets_file" "$total_per_dir" "$target_origin" "$stream_mode"

        [[ "$STOP_SCAN" -eq 1 || -f "${WORK_DIR}/stop" ]] && break

        if [[ "$RECURSIVE" -eq 1 && "$cur_depth" -lt "$MAX_DEPTH" && -s "${WORK_DIR}/next_dirs.txt" ]]; then
            local next_d
            while IFS= read -r next_d; do
                [[ -z "$next_d" ]] && continue
                next_d="${next_d%/}/"
                if [[ -z "${VISITED_DIRS[$next_d]:-}" ]]; then
                    VISITED_DIRS["$next_d"]=1
                    QUEUE_URLS+=("$next_d")
                    QUEUE_DEPTHS+=($((cur_depth + 1)))
                fi
            done < "${WORK_DIR}/next_dirs.txt"
        fi
    done

    # Deduplicate final results by (status + url) preserving discovery order
    local final_tsv="${WORK_DIR}/final_results.tsv"
    LC_ALL=C awk -F'\t' '!seen[$1 FS $4]++' "${WORK_DIR}/results.tsv" > "$final_tsv"

    DISCOVERED_COUNT="$(wc -l < "$final_tsv" | tr -d '[:space:]')"
    DIR_COUNT="$(wc -l < "${WORK_DIR}/dirs.log" | tr -d '[:space:]')"
    ERROR_COUNT="$(wc -l < "${WORK_DIR}/err.log" | tr -d '[:space:]')"

    local elapsed
    elapsed="$(_elapsed_since "$SCAN_START_EPOCH")"

    # Write output report if requested
    if [[ -n "$OUTPUT_FILE" ]]; then
        generate_report \
            "$final_tsv" \
            "$OUTPUT_FILE" \
            "$OUTPUT_FORMAT" \
            "$TARGET_URL" \
            "$WORDLIST" \
            "$TOTAL_REQUESTS" \
            "$DISCOVERED_COUNT" \
            "$ERROR_COUNT" \
            "$elapsed"
    fi

    if [[ "${QUIET:-0}" -eq 0 ]]; then
        print_divider
        if [[ "$INTERRUPTED" -eq 1 ]]; then
            log_warn "Scan interrupted by user."
        else
            log_success "Scan complete!"
        fi
        printf '  %sTotal Requests :%s %s\n' "${C_GRAY}" "${C_RESET}" "$TOTAL_REQUESTS"
        printf '  %sDiscovered     :%s %s%s%s\n' "${C_GRAY}" "${C_RESET}" "${C_GREEN}${C_BOLD}" "$DISCOVERED_COUNT" "${C_RESET}"
        printf '  %sDirectories    :%s %s%s%s\n' "${C_GRAY}" "${C_RESET}" "${C_CYAN}${C_BOLD}" "$DIR_COUNT" "${C_RESET}"
        printf '  %sErrors         :%s %s\n' "${C_GRAY}" "${C_RESET}" "$ERROR_COUNT"
        printf '  %sElapsed Time   :%s %ss\n' "${C_GRAY}" "${C_RESET}" "$elapsed"
        if [[ -n "$OUTPUT_FILE" ]]; then
            printf '  %sReport Saved   :%s %s (%s)\n' "${C_GRAY}" "${C_RESET}" "$OUTPUT_FILE" "${OUTPUT_FORMAT^^}"
        fi
    fi

    # Explicitly clean up before returning
    scanner_cleanup
    trap - INT TERM EXIT

    if [[ "$INTERRUPTED" -eq 1 ]]; then
        return 130
    fi
    return 0
}
