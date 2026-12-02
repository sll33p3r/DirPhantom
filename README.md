# DirPhantom

**DirPhantom** is a professional, pure-Bash web directory and file discovery tool built for Kali Linux, Debian, Ubuntu, and Bash 4.3+ environments using standard Linux utilities and `curl`.

> **Legal & Ethical Notice:** Use DirPhantom only against systems you own or have explicit written authorization to test.

---

## Features

- **100% Pure Bash (4.3+)** — No Python, Go, Node.js, Ruby, or PHP runtime required.
- **Concurrent Worker Pool** — FIFO semaphore concurrency control (`-t, --threads`) with atomic `ln -T` output/report synchronization.
- **Rate Limiting & Timeouts** — Synchronized request pacing (`--delay`) plus `--timeout` and `--connect-timeout`.
- **Recursive Discovery** — Breadth-first recursive scanning (`-r, --recursive`) with configurable `--depth`, same-origin redirect verification, and visited-directory deduplication.
- **Extension Expansion & Deduplication** — Streaming `awk` wordlist normalization (CRLF-safe, strips `#` comments and blank lines, avoids duplicate `.ext` suffixes) without loading huge wordlists into Bash arrays.
- **Accurate HTTP Telemetry** — Extracts HTTP status code, response size (bytes), response time (seconds), and redirect `Location` destination via `curl` without fabricating fake responses on errors.
- **Flexible Filtering** — Exclude codes (`-x, --exclude`, defaults to `404`) or match explicit status codes (`-mc, --match-codes`).
- **Multi-Format Reporting** — Atomic TXT, RFC 4180 CSV, and RFC 8259 JSON report generation (`-o, --output`, `--format`).
- **Graceful Signal Handling** — `SIGINT` (`CTRL+C`) / `SIGTERM` traps cleanly terminate child `curl` processes, remove temporary directories, and restore the terminal cursor.
- **Built-in Dependency Checker** — Verifies Bash 4.3+ and required runtime utilities (`curl`, `awk`, `sed`, `mktemp`, `wc`, `date`, `tr`, `dirname`, `mkdir`, `rm`, `ln`, `mkfifo`, `mv`, `sleep`, `touch`, `cat`, `readlink`) while keeping `tput` and `ps` optional.

---

## Project Structure

```text
DirPhantom/
├── dirphantom.sh          # Main CLI entry point & dependency checker
├── lib/
│   ├── arguments.sh       # CLI argument parsing & input validation
│   ├── colors.sh          # ANSI/tput terminal UI helpers & banner
│   ├── http.sh            # curl-based HTTP probe engine
│   ├── reporter.sh        # Status filtering & TXT/CSV/JSON report writers
│   ├── scanner.sh         # Worker pool, rate limiter, recursion & traps
│   └── wordlist.sh        # Wordlist validation & streaming expansion
├── tests/
│   ├── mock_handler.sh    # Pure-Bash HTTP handler for local mock server
│   ├── mock_server.sh     # socat mock server lifecycle helper
│   ├── run_all.sh         # Master test runner
│   ├── test_arguments.sh  # Argument & URL validation tests
│   ├── test_helpers.sh    # Test assertion helpers
│   ├── test_http.sh       # HTTP engine tests
│   ├── test_hygiene.sh    # .gitignore & repository hygiene tests
│   ├── test_reporter.sh   # Filtering & TXT/CSV/JSON escaping tests
│   ├── test_scanner.sh    # Concurrency, rate limit, recursion, cleanup & SIGINT tests
│   └── test_wordlist.sh   # Wordlist normalization & deduplication tests
├── results/               # Default suggested directory for saved reports
├── LICENSE
└── README.md
```

---

## Dependencies & Installation

### System Dependencies

Required at runtime:
- `bash` (4.3+)
- `curl`
- `coreutils` (`mkdir`, `rm`, `ln`, `mkfifo`, `mv`, `wc`, `date`, `tr`, `dirname`, `sleep`, `touch`, `cat`, `readlink`)
- `awk`
- `sed`
- `mktemp`

Optional (gracefully skipped if absent):
- `tput` (terminal bold/cursor control; falls back to ANSI sequences)
- `ps` (fallback child-process lookup if `/proc` children is unavailable)
- `socat` *(required only to run the local mock server in `tests/`)*

On Debian / Ubuntu / Kali Linux:

```bash
sudo apt update && sudo apt install -y bash curl coreutils gawk sed socat
```

### Installation

```bash
cd DirPhantom
chmod +x dirphantom.sh lib/*.sh tests/*.sh
```

Optional system-wide symlink:

```bash
sudo ln -sf "$(pwd)/dirphantom.sh" /usr/local/bin/dirphantom
```

---

## Usage

```bash
./dirphantom.sh -u <URL> -w <WORDLIST> [OPTIONS]
```

### Required Arguments

| Flag | Description |
| --- | --- |
| `-u, --url <URL>` | Target base URL (`http://` or `https://`) |
| `-w, --wordlist <FILE>` | Path to wordlist file |

### Optional Arguments

| Flag | Description | Default |
| --- | --- | --- |
| `-t, --threads <N>` | Concurrent worker threads (`1..200`) | `10` |
| `-e, --extensions <LIST>` | Comma-separated extensions (e.g. `php,html,txt`) | *(none)* |
| `-o, --output <FILE>` | Output report path (`.txt`, `.csv`, `.json`) | *(none)* |
| `--format <FMT>` | Explicit report format (`txt`, `csv`, `json`) | inferred from `-o` |
| `-x, --exclude <CODES>` | Comma-separated HTTP status codes to exclude | `404` |
| `-mc, --match-codes <CODES>` | Comma-separated HTTP status codes to match | *(all non-excluded)* |
| `--timeout <SEC>` | Maximum request timeout in seconds | `10` |
| `--connect-timeout <SEC>` | Connection timeout in seconds | `5` |
| `-r, --recursive` | Enable recursive directory discovery | disabled |
| `--depth <N>` | Maximum recursion depth | `2` |
| `--delay <SEC>` | Delay between dispatches in seconds | `0` |
| `--user-agent <STRING>` | Custom `User-Agent` header | `DirPhantom/1.0.0` |
| `-k, --insecure` | Allow insecure TLS/SSL certificates | disabled |
| `-v, --verbose` | Detailed output (includes filtered responses and errors) | disabled |
| `-q, --quiet` | Minimal output (findings and errors only) | disabled |
| `--version` | Print version and exit | — |
| `-h, --help` | Print help menu and exit | — |

---

## Example Commands

Basic directory scan:

```bash
./dirphantom.sh -u https://example.com -w /usr/share/wordlists/dirb/common.txt
```

Scan with file extensions, 20 threads, and JSON output:

```bash
./dirphantom.sh -u https://example.com -w wordlist.txt -t 20 -e php,html,txt -o results/scan.json
```

Recursive scan up to depth 3 matching specific codes:

```bash
./dirphantom.sh -u https://example.com -w wordlist.txt -mc 200,301,302,403 -r --depth 3 -o results/recursive.csv
```

Rate-limited scan with custom User-Agent and timeout:

```bash
./dirphantom.sh -u http://127.0.0.1:8080 -w wordlist.txt --delay 0.2 --timeout 5 --user-agent "SecurityAudit/1.0" -v
```

---

## Running Tests

Run the full local test suite (uses a pure-Bash + `socat` mock HTTP server on `127.0.0.1`):

```bash
./tests/run_all.sh
```

### Verified Local Test Results

Executed locally with `./tests/run_all.sh` on GNU Bash 5.3.15:

| Suite | Assertions Run | Passed | Failed | Coverage |
| --- | --- | --- | --- | --- |
| Syntax (`bash -n`) | all `.sh` files | Pass | 0 | `dirphantom.sh`, `lib/*.sh`, `tests/*.sh` |
| `test_arguments.sh` | 45 | 45 | 0 | CLI flags, `=value` syntax, base-10 ints, URL/port/code/numeric validation |
| `test_wordlist.sh` | 10 | 10 | 0 | Validation, CRLF, dedupe, extensions, non-UTF8 bytes, spaces |
| `test_http.sh` | 18 | 18 | 0 | 200/404/301 extraction, redirect URL, User-Agent, brackets (`-g`), errors |
| `test_reporter.sh` | 26 | 26 | 0 | Status filters, TXT/CSV/JSON formatting, quote/comma escaping |
| `test_hygiene.sh` | 30 | 30 | 0 | `.gitignore` (`git check-ignore`), `results/.gitkeep`, no WAF files |
| `test_scanner.sh` | 61 | 61 | 0 | Concurrency, `--delay`, recursion, atomic locks, cleanup, `SIGINT`, >100k streaming |

Total: **190 assertions passed, 0 failed**.
