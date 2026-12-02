#!/usr/bin/env bash
# ==============================================================================
# DirPhantom - Status Filtering & Report Generation (TXT / CSV / JSON)
# ==============================================================================

[[ -n "${_DIRPHANTOM_REPORTER_LOADED:-}" ]] && return 0
_DIRPHANTOM_REPORTER_LOADED=1

# Determine whether an HTTP status code should be recorded/displayed.
# Args: <status> <match_codes_csv> <exclude_codes_csv>
# Returns 0 if included, 1 if filtered out.
should_record_status() {
    local status="$1"
    local match_codes="${2:-}"
    local exclude_codes="${3:-}"

    [[ "$status" =~ ^[0-9]{3}$ ]] || return 1
    [[ "$status" == "000" ]] && return 1

    # Explicit exclusions take priority
    if [[ -n "$exclude_codes" ]]; then
        if [[ ",$exclude_codes," == *",$status,"* ]]; then
            return 1
        fi
    fi

    # Explicit matches when specified
    if [[ -n "$match_codes" ]]; then
        if [[ ",$match_codes," == *",$status,"* ]]; then
            return 0
        fi
        return 1
    fi

    # Default behavior when neither -mc nor -x is given: exclude 404
    if [[ -z "$exclude_codes" && "$status" == "404" ]]; then
        return 1
    fi

    return 0
}

# Escape a string for safe JSON output (RFC 8259)
json_escape() {
    local input="$1"
    printf '%s' "$input" | LC_ALL=C awk '
    BEGIN { ORS=""; RS="" }
    {
        gsub(/\\/, "\\\\")
        gsub(/"/, "\\\"")
        gsub(/\b/, "\\b")
        gsub(/\f/, "\\f")
        gsub(/\t/, "\\t")
        gsub(/\r/, "\\r")
        gsub(/\n/, "\\n")
        printf "%s", $0
    }'
}

# Escape a field for safe CSV output (RFC 4180)
csv_escape() {
    local val="$1"
    # Double any internal quotes
    val="${val//\"/\"\"}"
    if [[ "$val" == *","* || "$val" == *"\""* || "$val" == *$'\n'* || "$val" == *$'\r'* ]]; then
        printf '"%s"' "$val"
    else
        printf '%s' "$val"
    fi
}

# Generate TXT report from TSV results (status\tsize\ttime\turl\tredirect)
_write_txt_report() {
    local tsv_file="$1"
    local tmp_out="$2"
    local target="$3"
    local wordlist="$4"
    local total_reqs="$5"
    local discovered="$6"
    local errors="$7"
    local elapsed="$8"
    local timestamp="$9"

    {
        printf '==================================================================\n'
        printf 'DirPhantom Scan Report\n'
        printf '==================================================================\n'
        printf 'Timestamp   : %s\n' "$timestamp"
        printf 'Target      : %s\n' "$target"
        printf 'Wordlist    : %s\n' "$wordlist"
        printf 'Requests    : %s\n' "$total_reqs"
        printf 'Discovered  : %s\n' "$discovered"
        printf 'Errors      : %s\n' "$errors"
        printf 'Elapsed (s) : %s\n' "$elapsed"
        printf '==================================================================\n'
        printf '%-6s %-10s %-10s %-45s %s\n' "STATUS" "SIZE(B)" "TIME(s)" "URL" "REDIRECT"
        printf '%-6s %-10s %-10s %-45s %s\n' "------" "-------" "-------" "---" "--------"

        if [[ -s "$tsv_file" ]]; then
            local status size time_s url redir
            while IFS=$'\t' read -r status size time_s url redir; do
                [[ -z "$status" ]] && continue
                printf '%-6s %-10s %-10s %-45s %s\n' \
                    "$status" "$size" "$time_s" "$url" "${redir:--}"
            done < "$tsv_file"
        else
            printf '(No matching endpoints discovered)\n'
        fi
    } > "$tmp_out"
}

# Generate CSV report from TSV results
_write_csv_report() {
    local tsv_file="$1"
    local tmp_out="$2"

    {
        printf 'url,http_status,response_size,response_time,redirect_destination\n'
        if [[ -s "$tsv_file" ]]; then
            local status size time_s url redir
            while IFS=$'\t' read -r status size time_s url redir; do
                [[ -z "$status" ]] && continue
                printf '%s,%s,%s,%s,%s\n' \
                    "$(csv_escape "$url")" \
                    "$(csv_escape "$status")" \
                    "$(csv_escape "$size")" \
                    "$(csv_escape "$time_s")" \
                    "$(csv_escape "${redir:-}")"
            done < "$tsv_file"
        fi
    } > "$tmp_out"
}

# Generate valid JSON report from TSV results
_write_json_report() {
    local tsv_file="$1"
    local tmp_out="$2"
    local target="$3"
    local wordlist="$4"
    local total_reqs="$5"
    local discovered="$6"
    local errors="$7"
    local elapsed="$8"
    local timestamp="$9"

    # Use LC_ALL=C awk for fast, safe JSON generation with full escaping
    LC_ALL=C awk -F'\t' \
        -v target="$target" \
        -v wordlist="$wordlist" \
        -v total_reqs="$total_reqs" \
        -v discovered="$discovered" \
        -v errors="$errors" \
        -v elapsed="$elapsed" \
        -v timestamp="$timestamp" '
    function jesc(s) {
        gsub(/\\/, "\\\\", s)
        gsub(/"/, "\\\"", s)
        gsub(/\b/, "\\b", s)
        gsub(/\f/, "\\f", s)
        gsub(/\t/, "\\t", s)
        gsub(/\r/, "\\r", s)
        gsub(/\n/, "\\n", s)
        return s
    }
    BEGIN {
        printf "{\n"
        printf "  \"tool\": \"DirPhantom\",\n"
        printf "  \"timestamp\": \"%s\",\n", jesc(timestamp)
        printf "  \"target\": \"%s\",\n", jesc(target)
        printf "  \"wordlist\": \"%s\",\n", jesc(wordlist)
        printf "  \"summary\": {\n"
        printf "    \"total_requests\": %d,\n", total_reqs + 0
        printf "    \"discovered\": %d,\n", discovered + 0
        printf "    \"errors\": %d,\n", errors + 0
        printf "    \"elapsed_seconds\": %s\n", (elapsed ~ /^[0-9]+(\.[0-9]+)?$/ ? elapsed : 0)
        printf "  },\n"
        printf "  \"results\": [\n"
        first = 1
    }
    NF >= 4 && $1 != "" {
        status = $1 + 0
        size = $2 + 0
        rtime = ($3 ~ /^[0-9]+(\.[0-9]+)?$/ ? $3 : 0)
        url = $4
        redir = (NF >= 5 ? $5 : "")
        if (!first) {
            printf ",\n"
        }
        first = 0
        printf "    {\n"
        printf "      \"url\": \"%s\",\n", jesc(url)
        printf "      \"http_status\": %d,\n", status
        printf "      \"response_size\": %d,\n", size
        printf "      \"response_time\": %s,\n", rtime
        if (redir != "") {
            printf "      \"redirect_destination\": \"%s\"\n", jesc(redir)
        } else {
            printf "      \"redirect_destination\": null\n"
        }
        printf "    }"
    }
    END {
        printf "\n  ]\n}\n"
    }' "$tsv_file" > "$tmp_out"
}

# Main report writer entry point
generate_report() {
    local tsv_file="$1"
    local output_file="$2"
    local format="${3:-txt}"
    local target="$4"
    local wordlist="$5"
    local total_reqs="${6:-0}"
    local discovered="${7:-0}"
    local errors="${8:-0}"
    local elapsed="${9:-0}"

    local timestamp
    timestamp="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

    local tmp_out
    tmp_out="$(mktemp "$(dirname "$output_file")/.dirphantom_report.XXXXXX")"

    case "${format,,}" in
        json)
            _write_json_report "$tsv_file" "$tmp_out" "$target" "$wordlist" \
                "$total_reqs" "$discovered" "$errors" "$elapsed" "$timestamp"
            ;;
        csv)
            _write_csv_report "$tsv_file" "$tmp_out"
            ;;
        txt|*)
            _write_txt_report "$tsv_file" "$tmp_out" "$target" "$wordlist" \
                "$total_reqs" "$discovered" "$errors" "$elapsed" "$timestamp"
            ;;
    esac

    mv -f "$tmp_out" "$output_file"
}
