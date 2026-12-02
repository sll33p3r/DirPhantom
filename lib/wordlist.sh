#!/usr/bin/env bash
# ==============================================================================
# DirPhantom - Memory-Efficient Wordlist Processing & Extension Expansion
# ==============================================================================

[[ -n "${_DIRPHANTOM_WORDLIST_LOADED:-}" ]] && return 0
_DIRPHANTOM_WORDLIST_LOADED=1

# Validate that a wordlist exists, is a readable regular file, and has valid entries
validate_wordlist() {
    local wl="$1"
    if [[ -z "$wl" ]]; then
        log_error "Wordlist path cannot be empty."
        return 1
    fi
    if [[ ! -e "$wl" ]]; then
        log_error "Wordlist file does not exist: '$wl'"
        return 1
    fi
    if [[ -d "$wl" ]]; then
        log_error "Wordlist path is a directory, expected a file: '$wl'"
        return 1
    fi
    if [[ ! -r "$wl" ]]; then
        log_error "Wordlist file is not readable: '$wl'"
        return 1
    fi
    if [[ ! -s "$wl" ]]; then
        log_error "Wordlist file is empty: '$wl'"
        return 1
    fi

    # Verify there is at least one non-empty, non-comment line (LC_ALL=C avoids multibyte locale warnings)
    local has_entries
    has_entries="$(LC_ALL=C awk '
        {
            gsub(/\r$/, "")
            gsub(/^[[:space:]]+|[[:space:]]+$/, "")
            if ($0 != "" && substr($0, 1, 1) != "#") {
                print 1
                exit 0
            }
        }
    ' "$wl")"

    if [[ "$has_entries" != "1" ]]; then
        log_error "Wordlist contains no usable entries (only comments/blank lines): '$wl'"
        return 1
    fi

    return 0
}

# Stream cleaned, extension-expanded, deduplicated relative paths to stdout.
# Memory-efficient: uses LC_ALL=C streaming awk (safe for non-UTF8 wordlists like rockyou.txt)
# and caps the in-memory dedupe map for multi-million-line wordlists.
generate_target_paths() {
    local wl="$1"
    local ext_csv="${2:-}"
    local max_dedupe="${3:-200000}"

    LC_ALL=C awk -v ext_csv="$ext_csv" -v max_dedupe="$max_dedupe" '
    BEGIN {
        n_ext = 0
        seen_count = 0
        if (ext_csv != "") {
            count = split(ext_csv, raw_exts, ",")
            for (i = 1; i <= count; i++) {
                e = raw_exts[i]
                gsub(/^[[:space:].]+|[[:space:]]+$/, "", e)
                if (e != "" && !seen_ext[e]++) {
                    exts[++n_ext] = e
                }
            }
        }
    }
    function is_dup(p) {
        if (p in seen_path) {
            return 1
        }
        if (seen_count < max_dedupe) {
            seen_path[p] = 1
            seen_count++
        }
        return 0
    }
    {
        # Strip CR, ASCII control chars, and trim whitespace; skip blank and # comments
        gsub(/\r$/, "")
        gsub(/[\x00-\x1f\x7f]/, "")
        gsub(/^[ \t]+|[ \t]+$/, "")
        if ($0 == "" || substr($0, 1, 1) == "#") {
            next
        }

        # Strip leading slashes so joining with base URL is uniform
        word = $0
        while (substr(word, 1, 1) == "/") {
            word = substr(word, 2)
        }
        if (word == "") {
            next
        }

        # Encode internal spaces so curl never rejects malformed URLs
        gsub(/ /, "%20", word)

        # Emit base entry if not seen
        if (!is_dup(word)) {
            print word
        }

        # Expand extensions when word does not end with a slash
        if (n_ext > 0 && substr(word, length(word), 1) != "/") {
            for (i = 1; i <= n_ext; i++) {
                ext = exts[i]
                suffix = "." ext
                slen = length(suffix)
                wlen = length(word)
                # Avoid duplicating extension if word already ends with .ext
                if (wlen >= slen && substr(word, wlen - slen + 1) == suffix) {
                    continue
                }
                candidate = word suffix
                if (!is_dup(candidate)) {
                    print candidate
                }
            }
        }
    }
    ' "$wl"
}

# Build normalized targets file in workdir and echo line count
prepare_targets_file() {
    local wl="$1"
    local ext_csv="${2:-}"
    local dest_file="$3"

    generate_target_paths "$wl" "$ext_csv" > "$dest_file"
    LC_ALL=C wc -l < "$dest_file" | tr -d '[:space:]'
}
