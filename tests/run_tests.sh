#!/usr/bin/env bash
# Automated tests for the Cron-Based Automated Report Generator.
# The tests use a temporary directory and a isolated test crontab command, so they do
# not modify the user's real crontab or project reports.

set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
GENERATOR="$PROJECT_ROOT/src/report_generator.sh"
CRON_INSTALLER="$PROJECT_ROOT/src/install_cron.sh"
TEST_ROOT="$(mktemp -d)"
PASS_COUNT=0
FAIL_COUNT=0

cleanup() {
    rm -rf -- "$TEST_ROOT"
}
trap cleanup EXIT

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf 'PASS: %s\n' "$1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf 'FAIL: %s\n' "$1"
    if [[ -n "${2:-}" ]]; then
        printf '      %s\n' "$2"
    fi
}

assert_contains() {
    local description="$1"
    local file="$2"
    local expected="$3"
    if grep -Fq -- "$expected" "$file"; then
        pass "$description"
    else
        fail "$description" "Expected to find: $expected"
    fi
}

assert_file_exists() {
    local description="$1"
    local file="$2"
    if [[ -f "$file" ]]; then
        pass "$description"
    else
        fail "$description" "Missing file: $file"
    fi
}

printf 'Running Cron-Based Automated Report Generator tests...\n\n'

# Test 1: Help text is available and exits successfully.
"$GENERATOR" --help > "$TEST_ROOT/help.txt" 2>&1
if [[ $? -eq 0 ]]; then
    pass 'Help option exits successfully'
else
    fail 'Help option exits successfully'
fi
assert_contains 'Help text explains the log option' "$TEST_ROOT/help.txt" '--log FILE'

# Test 2: A report is generated from a known log file.
KNOWN_LOG="$TEST_ROOT/known.log"
cat > "$KNOWN_LOG" <<'EOF'
2026-12-17 10:00:00 INFO 10.0.0.1 login successful status 200
2026-12-17 10:01:00 INFO 10.0.0.1 dashboard opened status 200
2026-12-17 10:02:00 WARNING disk usage is high
2026-12-17 10:03:00 ERROR 10.0.0.2 database timeout status 500
2026-12-17 10:04:00 ERROR 10.0.0.3 database timeout status 500
2026-12-17 10:05:00 CRITICAL service stopped status 503
EOF

OUTPUT_ONE="$TEST_ROOT/output-one"
"$GENERATOR" \
    --log "$KNOWN_LOG" \
    --output-dir "$OUTPUT_ONE" \
    --cpu-sample-seconds 0 \
    --error-threshold 10 \
    > "$TEST_ROOT/run-one.txt" 2>&1
RUN_ONE_STATUS=$?
if [[ $RUN_ONE_STATUS -eq 0 ]]; then
    pass 'Report generation exits successfully'
else
    fail 'Report generation exits successfully' "Exit code: $RUN_ONE_STATUS"
fi
assert_file_exists 'Latest report is created' "$OUTPUT_ONE/latest.txt"
assert_file_exists 'History CSV is created' "$OUTPUT_ONE/history.csv"
assert_contains 'Known log line count is reported' "$OUTPUT_ONE/latest.txt" 'Total lines analysed: 6'
assert_contains 'INFO count is correct' "$OUTPUT_ONE/latest.txt" 'INFO: 2'
assert_contains 'WARNING count is correct' "$OUTPUT_ONE/latest.txt" 'WARNING: 1'
assert_contains 'ERROR count is correct' "$OUTPUT_ONE/latest.txt" 'ERROR: 2'
assert_contains 'CRITICAL count is correct' "$OUTPUT_ONE/latest.txt" 'CRITICAL/FATAL: 1'
assert_contains 'HTTP 5xx count is correct' "$OUTPUT_ONE/latest.txt" '5xx=3'
assert_contains 'Top client IP is identified' "$OUTPUT_ONE/latest.txt" '10.0.0.1 (2 requests)'
assert_contains 'Critical status is reported' "$OUTPUT_ONE/latest.txt" 'Overall status: CRITICAL'

ARCHIVED_REPORT="$(find "$OUTPUT_ONE" -type f -name 'report_*.txt' | head -1)"
if [[ -n "$ARCHIVED_REPORT" ]]; then
    pass 'Timestamped report is archived'
else
    fail 'Timestamped report is archived'
fi

# Test 3: Existing history is included in the trend calculation.
OUTPUT_TREND="$TEST_ROOT/output-trend"
mkdir -p "$OUTPUT_TREND"
cat > "$OUTPUT_TREND/history.csv" <<'EOF'
timestamp,cpu_percent,memory_percent,disk_percent,load_1m,error_count
2026-12-17T09:00:00+0500,10.0,40.0,50,0.50,1
2026-12-17T09:05:00+0500,20.0,45.0,51,0.60,2
2026-12-17T09:10:00+0500,30.0,50.0,52,0.70,3
EOF
"$GENERATOR" \
    --log "$KNOWN_LOG" \
    --output-dir "$OUTPUT_TREND" \
    --cpu-sample-seconds 0 \
    --trend-points 10 \
    > "$TEST_ROOT/run-trend.txt" 2>&1
assert_contains 'Trend uses previous readings plus the current reading' \
    "$OUTPUT_TREND/latest.txt" 'Trend points used: 4'
HISTORY_LINES="$(wc -l < "$OUTPUT_TREND/history.csv" | tr -d ' ')"
if [[ "$HISTORY_LINES" -eq 5 ]]; then
    pass 'Current reading is appended to history'
else
    fail 'Current reading is appended to history' "History lines: $HISTORY_LINES"
fi

# Test 4: A missing log is reported as a warning instead of crashing.
OUTPUT_MISSING="$TEST_ROOT/output-missing"
"$GENERATOR" \
    --log "$TEST_ROOT/does-not-exist.log" \
    --output-dir "$OUTPUT_MISSING" \
    --cpu-sample-seconds 0 \
    > "$TEST_ROOT/run-missing.txt" 2>&1
MISSING_STATUS=$?
if [[ $MISSING_STATUS -eq 0 ]]; then
    pass 'Missing log does not crash the generator'
else
    fail 'Missing log does not crash the generator' "Exit code: $MISSING_STATUS"
fi
assert_contains 'Missing log warning appears in the report' \
    "$OUTPUT_MISSING/latest.txt" 'log file not found:'

# Test 5: Invalid thresholds are rejected with exit code 2.
"$GENERATOR" --cpu-threshold 101 > "$TEST_ROOT/invalid.txt" 2>&1
INVALID_STATUS=$?
if [[ $INVALID_STATUS -eq 2 ]]; then
    pass 'Invalid threshold is rejected'
else
    fail 'Invalid threshold is rejected' "Exit code: $INVALID_STATUS"
fi

# Test 6: Retention removes old archived reports but keeps recent reports.
OUTPUT_RETENTION="$TEST_ROOT/output-retention"
mkdir -p "$OUTPUT_RETENTION/2020/01" "$OUTPUT_RETENTION/2026/12"
printf 'old report\n' > "$OUTPUT_RETENTION/2020/01/report_old.txt"
printf 'recent report\n' > "$OUTPUT_RETENTION/2026/12/report_recent.txt"
touch -d '40 days ago' "$OUTPUT_RETENTION/2020/01/report_old.txt"
"$GENERATOR" \
    --log "$KNOWN_LOG" \
    --output-dir "$OUTPUT_RETENTION" \
    --cpu-sample-seconds 0 \
    --retention-days 30 \
    > "$TEST_ROOT/run-retention.txt" 2>&1
if [[ ! -e "$OUTPUT_RETENTION/2020/01/report_old.txt" ]]; then
    pass 'Retention deletes reports older than the limit'
else
    fail 'Retention deletes reports older than the limit'
fi
assert_file_exists 'Retention keeps recent reports' \
    "$OUTPUT_RETENTION/2026/12/report_recent.txt"

# Test 7: The lock prevents overlapping report generation.
if command -v flock >/dev/null 2>&1; then
    OUTPUT_LOCK="$TEST_ROOT/output-lock"
    mkdir -p "$OUTPUT_LOCK"
    (
        flock -x "$OUTPUT_LOCK/.report_generator.lock" sleep 2
    ) &
    LOCK_HOLDER_PID=$!
    sleep 0.3
    "$GENERATOR" \
        --log "$KNOWN_LOG" \
        --output-dir "$OUTPUT_LOCK" \
        --cpu-sample-seconds 0 \
        > "$TEST_ROOT/run-lock.txt" 2>&1
    LOCK_STATUS=$?
    wait "$LOCK_HOLDER_PID" 2>/dev/null || true
    if [[ $LOCK_STATUS -eq 3 ]]; then
        pass 'Lock prevents overlapping runs'
    else
        fail 'Lock prevents overlapping runs' "Exit code: $LOCK_STATUS"
    fi
else
    printf 'SKIP: flock is unavailable, so the lock test was not run.\n'
fi

# Test 8: Cron installation is idempotent, preserves existing entries, and
# removal deletes only this project's entry. An isolated test crontab protects the real one.
TEST_BIN="$TEST_ROOT/test-bin"
mkdir -p "$TEST_BIN"
export TEST_CRONTAB_FILE="$TEST_ROOT/test-crontab.txt"
printf '15 8 * * * /usr/bin/echo existing-job\n' > "$TEST_CRONTAB_FILE"
cat > "$TEST_BIN/crontab" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-l" ]]; then
    cat "$TEST_CRONTAB_FILE" 2>/dev/null || exit 1
elif [[ "${1:-}" == "-" ]]; then
    cat > "$TEST_CRONTAB_FILE"
else
    exit 2
fi
EOF
chmod +x "$TEST_BIN/crontab"

PATH="$TEST_BIN:$PATH" "$CRON_INSTALLER" --every-minutes 1 \
    > "$TEST_ROOT/cron-install-one.txt" 2>&1
PATH="$TEST_BIN:$PATH" "$CRON_INSTALLER" --schedule '0 * * * *' \
    > "$TEST_ROOT/cron-install-two.txt" 2>&1

MARKER_COUNT="$(grep -c 'CSC322_CRON_REPORT_GENERATOR' "$TEST_CRONTAB_FILE" || true)"
if [[ "$MARKER_COUNT" -eq 1 ]]; then
    pass 'Cron installation does not create duplicates'
else
    fail 'Cron installation does not create duplicates' "Marker count: $MARKER_COUNT"
fi
assert_contains 'Existing cron entry is preserved' \
    "$TEST_CRONTAB_FILE" 'existing-job'
assert_contains 'Updated hourly schedule is installed' \
    "$TEST_CRONTAB_FILE" '0 * * * * /bin/bash'

PATH="$TEST_BIN:$PATH" "$CRON_INSTALLER" --remove \
    > "$TEST_ROOT/cron-remove.txt" 2>&1
if grep -Fq 'CSC322_CRON_REPORT_GENERATOR' "$TEST_CRONTAB_FILE"; then
    fail 'Cron removal deletes the project entry'
else
    pass 'Cron removal deletes the project entry'
fi
assert_contains 'Cron removal preserves other entries' \
    "$TEST_CRONTAB_FILE" 'existing-job'

printf '\nTest summary: %d passed, %d failed.\n' "$PASS_COUNT" "$FAIL_COUNT"
if (( FAIL_COUNT > 0 )); then
    exit 1
fi
