#!/usr/bin/env bash
# Cron-Based Automated Report Generator
# CSC322 Operating Systems - Project 34
# Group members: Moomna Taskeen (FA24-BCS-050), Tasmiya Malik (FA24-BCS-121)
#
# The script collects CPU, memory and disk metrics, analyses a log file with
# sed/awk, stores readings in a CSV history file, calculates trends with Bash
# arrays, and archives a timestamped report. It is designed to be run manually
# for testing and automatically by cron for normal use.

set -o pipefail
umask 022

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

# Default settings. A configuration file or command-line option can override
# these values. Relative paths are resolved from the project directory, which
# is important because cron does not start in the project folder.
LOG_FILE=""
OUTPUT_DIR="$PROJECT_ROOT/reports"
HISTORY_FILE=""
DISK_PATH="/"
CPU_THRESHOLD=85
MEMORY_THRESHOLD=90
DISK_THRESHOLD=90
ERROR_THRESHOLD=10
RETENTION_DAYS=30
TREND_POINTS=10
CPU_SAMPLE_SECONDS=1
CONFIG_FILE=""
LOCK_DIR=""
LOCK_FD_OPEN=0

usage() {
    cat <<'EOF'
Usage: report_generator.sh [options]

Options:
  --config FILE              Read settings from a key=value configuration file
  --log FILE                 Log file to analyse
  --output-dir DIR           Directory where reports are archived
  --history FILE             CSV history file used for trend calculation
  --disk-path PATH           Filesystem path to check (default: /)
  --cpu-threshold N          CPU warning threshold, 0-100 (default: 85)
  --memory-threshold N       Memory warning threshold, 0-100 (default: 90)
  --disk-threshold N         Disk warning threshold, 0-100 (default: 90)
  --error-threshold N        Error-count warning threshold (default: 10)
  --retention-days N         Delete archived reports older than N days;
                             0 keeps reports forever (default: 30)
  --trend-points N           Number of recent readings used for trends
                             (default: 10)
  --cpu-sample-seconds N     CPU sampling interval, 0-5 seconds (default: 1)
  -h, --help                 Show this help message

Exit codes:
  0  Report generated successfully (warnings may be included in the report)
  2  Invalid option or configuration value
  3  Another copy of the generator is already running
  4  A required output file or directory could not be created
EOF
}

die_usage() {
    printf 'Error: %s\n' "$1" >&2
    printf 'Run with --help for usage information.\n' >&2
    exit 2
}

is_integer() {
    [[ "$1" =~ ^[0-9]+$ ]]
}

is_percentage() {
    is_integer "$1" && (( $1 >= 0 && $1 <= 100 ))
}

resolve_path() {
    local path="$1"
    if [[ -z "$path" || "$path" == /* ]]; then
        printf '%s\n' "$path"
    else
        printf '%s/%s\n' "$PROJECT_ROOT" "$path"
    fi
}

trim() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

# Read only recognised key=value pairs. The configuration file is never
# executed as shell code, so a copied or edited config cannot run commands.
load_config() {
    local file="$1"
    local line key value

    [[ -f "$file" ]] || die_usage "configuration file not found: $file"

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="$(trim "$line")"
        [[ -z "$line" || "$line" == \#* ]] && continue
        [[ "$line" == *=* ]] || die_usage "invalid configuration line: $line"

        key="$(trim "${line%%=*}")"
        value="$(trim "${line#*=}")"
        value="${value%\"}"
        value="${value#\"}"
        value="${value%\'}"
        value="${value#\'}"

        case "$key" in
            LOG_FILE) LOG_FILE="$value" ;;
            OUTPUT_DIR) OUTPUT_DIR="$value" ;;
            HISTORY_FILE) HISTORY_FILE="$value" ;;
            DISK_PATH) DISK_PATH="$value" ;;
            CPU_THRESHOLD) CPU_THRESHOLD="$value" ;;
            MEMORY_THRESHOLD) MEMORY_THRESHOLD="$value" ;;
            DISK_THRESHOLD) DISK_THRESHOLD="$value" ;;
            ERROR_THRESHOLD) ERROR_THRESHOLD="$value" ;;
            RETENTION_DAYS) RETENTION_DAYS="$value" ;;
            TREND_POINTS) TREND_POINTS="$value" ;;
            CPU_SAMPLE_SECONDS) CPU_SAMPLE_SECONDS="$value" ;;
            *) die_usage "unknown configuration key: $key" ;;
        esac
    done < "$file"
}

parse_arguments() {
    while (( $# > 0 )); do
        case "$1" in
            --config)
                (( $# >= 2 )) || die_usage "--config requires a file"
                CONFIG_FILE="$2"
                load_config "$(resolve_path "$CONFIG_FILE")"
                shift 2
                ;;
            --log)
                (( $# >= 2 )) || die_usage "--log requires a file"
                LOG_FILE="$2"
                shift 2
                ;;
            --output-dir)
                (( $# >= 2 )) || die_usage "--output-dir requires a directory"
                OUTPUT_DIR="$2"
                shift 2
                ;;
            --history)
                (( $# >= 2 )) || die_usage "--history requires a file"
                HISTORY_FILE="$2"
                shift 2
                ;;
            --disk-path)
                (( $# >= 2 )) || die_usage "--disk-path requires a path"
                DISK_PATH="$2"
                shift 2
                ;;
            --cpu-threshold)
                (( $# >= 2 )) || die_usage "--cpu-threshold requires a number"
                CPU_THRESHOLD="$2"
                shift 2
                ;;
            --memory-threshold)
                (( $# >= 2 )) || die_usage "--memory-threshold requires a number"
                MEMORY_THRESHOLD="$2"
                shift 2
                ;;
            --disk-threshold)
                (( $# >= 2 )) || die_usage "--disk-threshold requires a number"
                DISK_THRESHOLD="$2"
                shift 2
                ;;
            --error-threshold)
                (( $# >= 2 )) || die_usage "--error-threshold requires a number"
                ERROR_THRESHOLD="$2"
                shift 2
                ;;
            --retention-days)
                (( $# >= 2 )) || die_usage "--retention-days requires a number"
                RETENTION_DAYS="$2"
                shift 2
                ;;
            --trend-points)
                (( $# >= 2 )) || die_usage "--trend-points requires a number"
                TREND_POINTS="$2"
                shift 2
                ;;
            --cpu-sample-seconds)
                (( $# >= 2 )) || die_usage "--cpu-sample-seconds requires a number"
                CPU_SAMPLE_SECONDS="$2"
                shift 2
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die_usage "unknown option: $1"
                ;;
        esac
    done
}

validate_settings() {
    is_percentage "$CPU_THRESHOLD" || die_usage "CPU threshold must be an integer from 0 to 100"
    is_percentage "$MEMORY_THRESHOLD" || die_usage "memory threshold must be an integer from 0 to 100"
    is_percentage "$DISK_THRESHOLD" || die_usage "disk threshold must be an integer from 0 to 100"
    is_integer "$ERROR_THRESHOLD" || die_usage "error threshold must be a non-negative integer"
    is_integer "$RETENTION_DAYS" || die_usage "retention days must be a non-negative integer"
    is_integer "$TREND_POINTS" && (( TREND_POINTS >= 1 )) || die_usage "trend points must be at least 1"
    is_integer "$CPU_SAMPLE_SECONDS" && (( CPU_SAMPLE_SECONDS <= 5 )) || die_usage "CPU sample seconds must be an integer from 0 to 5"
    [[ -e "$DISK_PATH" ]] || die_usage "disk path does not exist: $DISK_PATH"

    OUTPUT_DIR="$(resolve_path "$OUTPUT_DIR")"
    LOG_FILE="$(resolve_path "$LOG_FILE")"
    if [[ -n "$HISTORY_FILE" ]]; then
        HISTORY_FILE="$(resolve_path "$HISTORY_FILE")"
    else
        HISTORY_FILE="$OUTPUT_DIR/history.csv"
    fi
}

cleanup() {
    if [[ -n "${TEMP_DIR:-}" && -d "${TEMP_DIR:-}" ]]; then
        rm -rf -- "$TEMP_DIR"
    fi
    if [[ -n "$LOCK_DIR" && -d "$LOCK_DIR" ]]; then
        rmdir -- "$LOCK_DIR" 2>/dev/null || true
    fi
}

acquire_lock() {
    local lock_file="$OUTPUT_DIR/.report_generator.lock"

    if command -v flock >/dev/null 2>&1; then
        exec 9>"$lock_file" || {
            printf 'Error: cannot create lock file: %s\n' "$lock_file" >&2
            exit 4
        }
        LOCK_FD_OPEN=1
        if ! flock -n 9; then
            printf 'Another report generator is already running. Exiting.\n' >&2
            exit 3
        fi
    else
        # Fallback for systems without flock: creating a directory is atomic.
        LOCK_DIR="$OUTPUT_DIR/.report_generator.lockdir"
        if ! mkdir -- "$LOCK_DIR" 2>/dev/null; then
            printf 'Another report generator is already running. Exiting.\n' >&2
            exit 3
        fi
    fi
}

read_cpu_counters() {
    awk '/^cpu[[:space:]]/ {
        idle = $5 + $6
        total = 0
        for (i = 2; i <= NF; i++) total += $i
        print total, idle
        exit
    }' /proc/stat
}

collect_cpu_usage() {
    local first_total first_idle second_total second_idle

    if [[ ! -r /proc/stat ]]; then
        printf '0.0\n'
        return
    fi

    read -r first_total first_idle < <(read_cpu_counters)
    if (( CPU_SAMPLE_SECONDS > 0 )); then
        sleep "$CPU_SAMPLE_SECONDS"
        read -r second_total second_idle < <(read_cpu_counters)
    else
        # With a zero-second sample, /proc/stat gives usage since boot.
        second_total="$first_total"
        second_idle="$first_idle"
        first_total=0
        first_idle=0
    fi

    awk -v total1="$first_total" -v idle1="$first_idle" \
        -v total2="$second_total" -v idle2="$second_idle" '
        BEGIN {
            total_delta = total2 - total1
            idle_delta = idle2 - idle1
            if (total_delta <= 0) {
                print "0.0"
            } else {
                printf "%.1f\n", (1 - idle_delta / total_delta) * 100
            }
        }'
}

collect_memory_usage() {
    awk '
        /^MemTotal:/ { total = $2 }
        /^MemAvailable:/ { available = $2 }
        /^MemFree:/ { free_mem = $2 }
        /^Buffers:/ { buffers = $2 }
        /^Cached:/ { cached = $2 }
        END {
            if (available == "") available = free_mem + buffers + cached
            used = total - available
            if (total > 0) {
                printf "%.1f %d %d %d\n", used * 100 / total, total / 1024, used / 1024, available / 1024
            } else {
                print "0.0 0 0 0"
            }
        }' /proc/meminfo
}

collect_disk_usage() {
    df -P -- "$DISK_PATH" 2>/dev/null | awk '
        NR == 2 {
            capacity = $5
            gsub(/%/, "", capacity)
            printf "%s %s %s %s %s\n", capacity, $2, $3, $4, $6
        }'
}

human_kb() {
    awk -v kb="$1" 'BEGIN {
        if (kb >= 1048576) printf "%.1f GB", kb / 1048576
        else if (kb >= 1024) printf "%.1f MB", kb / 1024
        else printf "%d KB", kb
    }'
}

# Analyse the selected log. sed removes terminal colour codes and carriage
# returns; awk counts severity levels, HTTP status classes and client IPs.
analyse_log() {
    local clean_log="$TEMP_DIR/clean.log"
    local counts_file="$TEMP_DIR/log_counts.txt"

    LOG_STATUS="not configured"
    LOG_TOTAL=0
    LOG_INFO=0
    LOG_WARNING=0
    LOG_ERROR=0
    LOG_CRITICAL=0
    LOG_DEBUG=0
    LOG_OTHER=0
    HTTP_2XX=0
    HTTP_3XX=0
    HTTP_4XX=0
    HTTP_5XX=0
    : > "$TEMP_DIR/top_ips.txt"
    : > "$TEMP_DIR/top_errors.txt"
    : > "$TEMP_DIR/recent_errors.txt"

    if [[ -z "$LOG_FILE" ]]; then
        if [[ -r /var/log/syslog ]]; then
            LOG_FILE="/var/log/syslog"
        elif [[ -r /var/log/messages ]]; then
            LOG_FILE="/var/log/messages"
        else
            LOG_STATUS="no readable default system log was found"
            return
        fi
    fi

    if [[ ! -e "$LOG_FILE" ]]; then
        LOG_STATUS="log file not found: $LOG_FILE"
        return
    fi
    if [[ ! -r "$LOG_FILE" ]]; then
        LOG_STATUS="log file is not readable: $LOG_FILE"
        return
    fi

    LOG_STATUS="analysed: $LOG_FILE"

    # Remove ANSI escape sequences and Windows carriage returns before parsing.
    sed -e $'s/\033\\[[0-9;]*m//g' -e 's/\r$//' -- "$LOG_FILE" > "$clean_log"

    awk '
        function clean_field(field) {
            gsub(/^[^0-9A-Za-z]+|[^0-9A-Za-z.]+$/, "", field)
            return field
        }
        {
            total++
            line = tolower($0)

            if (line ~ /(critical|fatal)/) critical++
            else if (line ~ /error/) error++
            else if (line ~ /(warning|warn)/) warning++
            else if (line ~ /info/) info++
            else if (line ~ /debug/) debug++
            else other++

            for (i = 1; i <= NF; i++) {
                field = clean_field($i)
                if (field ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {
                    ip_count[field]++
                }
                if (field ~ /^[1-5][0-9][0-9]$/) {
                    class = substr(field, 1, 1)
                    if (class == 2) http2++
                    else if (class == 3) http3++
                    else if (class == 4) http4++
                    else if (class == 5) http5++
                }
            }
        }
        END {
            printf "LOG_TOTAL=%d\n", total
            printf "LOG_INFO=%d\n", info
            printf "LOG_WARNING=%d\n", warning
            printf "LOG_ERROR=%d\n", error
            printf "LOG_CRITICAL=%d\n", critical
            printf "LOG_DEBUG=%d\n", debug
            printf "LOG_OTHER=%d\n", other
            printf "HTTP_2XX=%d\n", http2
            printf "HTTP_3XX=%d\n", http3
            printf "HTTP_4XX=%d\n", http4
            printf "HTTP_5XX=%d\n", http5
            for (ip in ip_count) {
                printf "IP\t%d\t%s\n", ip_count[ip], ip
            }
        }' "$clean_log" > "$counts_file"

    while IFS='=' read -r key value; do
        case "$key" in
            LOG_TOTAL) LOG_TOTAL="$value" ;;
            LOG_INFO) LOG_INFO="$value" ;;
            LOG_WARNING) LOG_WARNING="$value" ;;
            LOG_ERROR) LOG_ERROR="$value" ;;
            LOG_CRITICAL) LOG_CRITICAL="$value" ;;
            LOG_DEBUG) LOG_DEBUG="$value" ;;
            LOG_OTHER) LOG_OTHER="$value" ;;
            HTTP_2XX) HTTP_2XX="$value" ;;
            HTTP_3XX) HTTP_3XX="$value" ;;
            HTTP_4XX) HTTP_4XX="$value" ;;
            HTTP_5XX) HTTP_5XX="$value" ;;
        esac
    done < <(grep -E '^(LOG_|HTTP_)' "$counts_file" || true)

    awk -F '\t' '$1 == "IP" { print $2, $3 }' "$counts_file" \
        | sort -nr \
        | head -5 \
        | awk '{ printf "%s (%s requests)\n", $2, $1 }' \
        > "$TEMP_DIR/top_ips.txt"

    # Normalise timestamps and numbers so repeated errors can be grouped.
    grep -Ei 'error|critical|fatal' "$clean_log" 2>/dev/null \
        | sed -E \
            -e 's/^[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9]{2}:[0-9]{2}:[0-9]{2}[[:space:]]*//' \
            -e 's/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/<IP>/g' \
            -e 's/[0-9]+/#/g' \
            -e 's/[[:space:]]+/ /g' \
        | sort \
        | uniq -c \
        | sort -nr \
        | head -5 \
        | sed -E 's/^[[:space:]]*([0-9]+)[[:space:]]+(.*)$/\2 (\1 occurrences)/' \
        > "$TEMP_DIR/top_errors.txt" || true

    grep -Ei 'error|critical|fatal' "$clean_log" 2>/dev/null \
        | tail -5 > "$TEMP_DIR/recent_errors.txt" || true
}

append_history() {
    local history_dir
    history_dir="$(dirname -- "$HISTORY_FILE")"
    mkdir -p -- "$history_dir" || return 1

    if [[ ! -f "$HISTORY_FILE" ]]; then
        printf 'timestamp,cpu_percent,memory_percent,disk_percent,load_1m,error_count\n' > "$HISTORY_FILE" || return 1
    fi

    printf '%s,%s,%s,%s,%s,%s\n' \
        "$TIMESTAMP_ISO" "$CPU_USAGE" "$MEMORY_USAGE" "$DISK_USAGE" \
        "$LOAD_1M" "$ERROR_COUNT" >> "$HISTORY_FILE"
}

# Bash arrays hold the recent history. awk is used only for decimal arithmetic,
# which Bash cannot perform directly.
calculate_trends() {
    local -a timestamps=()
    local -a cpu_values=()
    local -a memory_values=()
    local -a disk_values=()
    local -a error_values=()
    local timestamp cpu memory disk load errors

    while IFS=',' read -r timestamp cpu memory disk load errors; do
        [[ "$timestamp" == "timestamp" ]] && continue
        [[ -z "$timestamp" ]] && continue
        timestamps+=("$timestamp")
        cpu_values+=("$cpu")
        memory_values+=("$memory")
        disk_values+=("$disk")
        error_values+=("$errors")
    done < <(tail -n "$TREND_POINTS" -- "$HISTORY_FILE")

    TREND_COUNT="${#timestamps[@]}"
    CPU_AVERAGE=0
    MEMORY_AVERAGE=0
    DISK_AVERAGE=0
    ERROR_AVERAGE=0
    CPU_TREND="Not enough data"
    MEMORY_TREND="Not enough data"
    DISK_TREND="Not enough data"
    ERROR_TREND="Not enough data"
    TREND_TABLE_FILE="$TEMP_DIR/trend_table.txt"
    : > "$TREND_TABLE_FILE"

    if (( TREND_COUNT == 0 )); then
        return
    fi

    local i
    for (( i = 0; i < TREND_COUNT; i++ )); do
        printf '%s  CPU %5.1f%%  Memory %5.1f%%  Disk %5.1f%%  Errors %s\n' \
            "${timestamps[$i]}" "${cpu_values[$i]}" "${memory_values[$i]}" \
            "${disk_values[$i]}" "${error_values[$i]}" >> "$TREND_TABLE_FILE"
    done

    read -r CPU_AVERAGE CPU_TREND < <(array_stats "${cpu_values[@]}")
    read -r MEMORY_AVERAGE MEMORY_TREND < <(array_stats "${memory_values[@]}")
    read -r DISK_AVERAGE DISK_TREND < <(array_stats "${disk_values[@]}")
    read -r ERROR_AVERAGE ERROR_TREND < <(array_stats "${error_values[@]}")
}

array_stats() {
    local -a values=("$@")
    local joined
    joined="$(IFS=,; printf '%s' "${values[*]}")"

    awk -v values="$joined" '
        BEGIN {
            count = split(values, a, ",")
            sum = 0
            for (i = 1; i <= count; i++) sum += a[i]
            average = (count > 0) ? sum / count : 0
            if (count < 2) {
                trend = "Not_enough_data"
            } else {
                difference = a[count] - a[1]
                if (difference > 0.5) trend = "Increasing"
                else if (difference < -0.5) trend = "Decreasing"
                else trend = "Stable"
            }
            printf "%.1f %s\n", average, trend
        }'
}

is_at_least() {
    awk -v value="$1" -v threshold="$2" 'BEGIN { exit !(value >= threshold) }'
}

build_alerts() {
    ALERTS=()
    OVERALL_STATUS="OK"

    if is_at_least "$CPU_USAGE" "$CPU_THRESHOLD"; then
        ALERTS+=("CPU usage ${CPU_USAGE}% is at or above the ${CPU_THRESHOLD}% threshold.")
        OVERALL_STATUS="WARNING"
    fi
    if is_at_least "$MEMORY_USAGE" "$MEMORY_THRESHOLD"; then
        ALERTS+=("Memory usage ${MEMORY_USAGE}% is at or above the ${MEMORY_THRESHOLD}% threshold.")
        OVERALL_STATUS="WARNING"
    fi
    if is_at_least "$DISK_USAGE" "$DISK_THRESHOLD"; then
        ALERTS+=("Disk usage ${DISK_USAGE}% is at or above the ${DISK_THRESHOLD}% threshold.")
        OVERALL_STATUS="WARNING"
    fi
    if (( ERROR_COUNT >= ERROR_THRESHOLD )); then
        ALERTS+=("Log error count ${ERROR_COUNT} is at or above the threshold of ${ERROR_THRESHOLD}.")
        OVERALL_STATUS="WARNING"
    fi
    if [[ "$LOG_STATUS" == log\ file\ not\ found:* || "$LOG_STATUS" == log\ file\ is\ not\ readable:* ]]; then
        ALERTS+=("$LOG_STATUS")
        OVERALL_STATUS="WARNING"
    fi

    # Critical log entries or very high disk usage need immediate attention.
    if (( LOG_CRITICAL > 0 )) || is_at_least "$DISK_USAGE" 95; then
        OVERALL_STATUS="CRITICAL"
    fi
}

write_report() {
    local archive_dir="$OUTPUT_DIR/$(date '+%Y/%m')"
    local report_name="report_${TIMESTAMP_FILE}_$$.txt"
    local summary_name="report_${TIMESTAMP_FILE}_$$.csv"

    mkdir -p -- "$archive_dir" || return 1
    REPORT_PATH="$archive_dir/$report_name"
    SUMMARY_PATH="$archive_dir/$summary_name"
    LATEST_PATH="$OUTPUT_DIR/latest.txt"

    {
        printf '============================================================\n'
        printf 'CRON-BASED AUTOMATED REPORT GENERATOR\n'
        printf '============================================================\n'
        printf 'Generated: %s\n' "$TIMESTAMP_HUMAN"
        printf 'Hostname: %s\n' "$HOSTNAME_VALUE"
        printf 'User: %s\n' "$USER_VALUE"
        printf 'Kernel: %s\n' "$KERNEL_VALUE"
        printf 'Overall status: %s\n' "$OVERALL_STATUS"
        printf '\n'

        printf 'SYSTEM METRICS\n'
        printf -- '------------------------------------------------------------\n'
        printf 'CPU usage: %s%%\n' "$CPU_USAGE"
        printf 'Memory usage: %s%% (%s MB used of %s MB; %s MB available)\n' \
            "$MEMORY_USAGE" "$MEMORY_USED_MB" "$MEMORY_TOTAL_MB" "$MEMORY_AVAILABLE_MB"
        printf 'Disk usage: %s%% on %s (%s used, %s available)\n' \
            "$DISK_USAGE" "$DISK_MOUNT" "$(human_kb "$DISK_USED_KB")" "$(human_kb "$DISK_AVAILABLE_KB")"
        printf 'Load average: %s (1 min), %s (5 min), %s (15 min)\n' \
            "$LOAD_1M" "$LOAD_5M" "$LOAD_15M"
        printf 'Uptime: %s\n' "$UPTIME_VALUE"
        printf 'Running processes: %s\n' "$PROCESS_COUNT"
        printf '\n'

        printf 'TOP PROCESSES BY CPU\n'
        printf -- '------------------------------------------------------------\n'
        if [[ -s "$TEMP_DIR/top_processes.txt" ]]; then
            cat "$TEMP_DIR/top_processes.txt"
        else
            printf 'Process information unavailable.\n'
        fi
        printf '\n'

        printf 'LOG ANALYSIS\n'
        printf -- '------------------------------------------------------------\n'
        printf 'Log status: %s\n' "$LOG_STATUS"
        printf 'Total lines analysed: %s\n' "$LOG_TOTAL"
        printf 'INFO: %s\n' "$LOG_INFO"
        printf 'WARNING: %s\n' "$LOG_WARNING"
        printf 'ERROR: %s\n' "$LOG_ERROR"
        printf 'CRITICAL/FATAL: %s\n' "$LOG_CRITICAL"
        printf 'DEBUG: %s\n' "$LOG_DEBUG"
        printf 'Other lines: %s\n' "$LOG_OTHER"
        printf 'Error-level entries: %s\n' "$ERROR_COUNT"
        printf 'HTTP status classes: 2xx=%s, 3xx=%s, 4xx=%s, 5xx=%s\n' \
            "$HTTP_2XX" "$HTTP_3XX" "$HTTP_4XX" "$HTTP_5XX"
        printf '\nTop client IP addresses:\n'
        if [[ -s "$TEMP_DIR/top_ips.txt" ]]; then
            sed 's/^/  - /' "$TEMP_DIR/top_ips.txt"
        else
            printf '  - None found\n'
        fi
        printf '\nMost frequent error messages:\n'
        if [[ -s "$TEMP_DIR/top_errors.txt" ]]; then
            sed 's/^/  - /' "$TEMP_DIR/top_errors.txt"
        else
            printf '  - None found\n'
        fi
        printf '\nRecent error entries:\n'
        if [[ -s "$TEMP_DIR/recent_errors.txt" ]]; then
            sed 's/^/  /' "$TEMP_DIR/recent_errors.txt"
        else
            printf '  None found\n'
        fi
        printf '\n'

        printf 'TREND ANALYSIS\n'
        printf -- '------------------------------------------------------------\n'
        printf 'Trend points used: %s\n' "$TREND_COUNT"
        printf 'Average CPU (%%): %s\n' "$CPU_AVERAGE"
        printf 'CPU trend: %s\n' "${CPU_TREND//_/ }"
        printf 'Average memory (%%): %s\n' "$MEMORY_AVERAGE"
        printf 'Memory trend: %s\n' "${MEMORY_TREND//_/ }"
        printf 'Average disk (%%): %s\n' "$DISK_AVERAGE"
        printf 'Disk trend: %s\n' "${DISK_TREND//_/ }"
        printf 'Average error count: %s\n' "$ERROR_AVERAGE"
        printf 'Error trend: %s\n' "${ERROR_TREND//_/ }"
        printf '\nRecent readings:\n'
        if [[ -s "$TREND_TABLE_FILE" ]]; then
            sed 's/^/  /' "$TREND_TABLE_FILE"
        else
            printf '  No history available yet.\n'
        fi
        printf '\n'

        printf 'ALERTS\n'
        printf -- '------------------------------------------------------------\n'
        if (( ${#ALERTS[@]} == 0 )); then
            printf 'No threshold alerts.\n'
        else
            local alert
            for alert in "${ALERTS[@]}"; do
                printf -- '- %s\n' "$alert"
            done
        fi
        printf '\n'
        printf 'History file: %s\n' "$HISTORY_FILE"
        printf 'Report archive: %s\n' "$REPORT_PATH"
    } > "$REPORT_PATH" || return 1

    {
        printf 'timestamp,hostname,status,cpu_percent,memory_percent,disk_percent,load_1m,error_count,log_lines\n'
        printf '%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
            "$TIMESTAMP_ISO" "$HOSTNAME_VALUE" "$OVERALL_STATUS" \
            "$CPU_USAGE" "$MEMORY_USAGE" "$DISK_USAGE" "$LOAD_1M" \
            "$ERROR_COUNT" "$LOG_TOTAL"
    } > "$SUMMARY_PATH" || return 1

    cp -- "$REPORT_PATH" "$LATEST_PATH" || return 1
}

apply_retention() {
    if (( RETENTION_DAYS > 0 )); then
        find "$OUTPUT_DIR" -type f \
            \( -name 'report_*.txt' -o -name 'report_*.csv' \) \
            -mtime +"$RETENTION_DAYS" -delete 2>/dev/null || true
    fi
}

main() {
    parse_arguments "$@"
    validate_settings

    mkdir -p -- "$OUTPUT_DIR" || {
        printf 'Error: cannot create output directory: %s\n' "$OUTPUT_DIR" >&2
        exit 4
    }

    TEMP_DIR="$(mktemp -d)" || {
        printf 'Error: cannot create a temporary directory.\n' >&2
        exit 4
    }
    trap cleanup EXIT
    acquire_lock

    TIMESTAMP_ISO="$(date '+%Y-%m-%dT%H:%M:%S%z')"
    TIMESTAMP_HUMAN="$(date '+%Y-%m-%d %H:%M:%S %Z')"
    TIMESTAMP_FILE="$(date '+%Y-%m-%d_%H%M%S')"
    HOSTNAME_VALUE="$(hostname 2>/dev/null || printf 'unknown')"
    USER_VALUE="$(id -un 2>/dev/null || printf 'unknown')"
    KERNEL_VALUE="$(uname -sr 2>/dev/null || printf 'unknown')"

    CPU_USAGE="$(collect_cpu_usage)"
    read -r MEMORY_USAGE MEMORY_TOTAL_MB MEMORY_USED_MB MEMORY_AVAILABLE_MB < <(collect_memory_usage)
    read -r DISK_USAGE DISK_TOTAL_KB DISK_USED_KB DISK_AVAILABLE_KB DISK_MOUNT < <(collect_disk_usage)
    DISK_USAGE="${DISK_USAGE:-0}"
    DISK_TOTAL_KB="${DISK_TOTAL_KB:-0}"
    DISK_USED_KB="${DISK_USED_KB:-0}"
    DISK_AVAILABLE_KB="${DISK_AVAILABLE_KB:-0}"
    DISK_MOUNT="${DISK_MOUNT:-$DISK_PATH}"

    read -r LOAD_1M LOAD_5M LOAD_15M _ < /proc/loadavg
    UPTIME_VALUE="$(awk '{ printf "%d hours %d minutes", $1 / 3600, ($1 % 3600) / 60 }' /proc/uptime)"
    PROCESS_COUNT="$(ps -e --no-headers 2>/dev/null | wc -l | tr -d ' ')"
    [[ "$PROCESS_COUNT" =~ ^[0-9]+$ ]] || PROCESS_COUNT=0

    {
        printf '%-8s %-24s %8s %8s\n' 'PID' 'COMMAND' '%CPU' '%MEM'
        ps -eo pid=,comm=,%cpu=,%mem= --sort=-%cpu 2>/dev/null \
            | head -5 \
            | awk '{ printf "%-8s %-24s %8s %8s\n", $1, $2, $3, $4 }'
    } > "$TEMP_DIR/top_processes.txt" || true

    analyse_log
    ERROR_COUNT=$((LOG_ERROR + LOG_CRITICAL))

    append_history || {
        printf 'Error: cannot write history file: %s\n' "$HISTORY_FILE" >&2
        exit 4
    }
    calculate_trends
    build_alerts

    write_report || {
        printf 'Error: cannot write report in: %s\n' "$OUTPUT_DIR" >&2
        exit 4
    }
    apply_retention

    printf '%s [%s] Report generated: %s\n' \
        "$TIMESTAMP_HUMAN" "$OVERALL_STATUS" "$REPORT_PATH" \
        >> "$OUTPUT_DIR/report_generator.log" 2>/dev/null || true

    printf 'Report generated successfully.\n'
    printf 'Status: %s\n' "$OVERALL_STATUS"
    printf 'Report: %s\n' "$REPORT_PATH"
    printf 'Summary CSV: %s\n' "$SUMMARY_PATH"
    printf 'Latest report: %s\n' "$LATEST_PATH"
}

main "$@"
