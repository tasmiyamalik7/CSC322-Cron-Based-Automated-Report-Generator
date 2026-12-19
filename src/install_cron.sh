#!/usr/bin/env bash
# Safely install, display, or remove the cron entry for Project 34.
# Existing crontab entries are preserved. Re-running install replaces the
# project's previous entry instead of creating duplicates.

set -o pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
GENERATOR="$SCRIPT_DIR/report_generator.sh"
MARKER="CSC322_CRON_REPORT_GENERATOR"

SCHEDULE="0 * * * *"
LOG_FILE="$PROJECT_ROOT/sample_logs/system.log"
OUTPUT_DIR="$PROJECT_ROOT/reports"
ACTION="install"
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: install_cron.sh [options]

Options:
  --schedule "MIN HOUR DOM MONTH DOW"
                         Cron schedule (default: "0 * * * *", hourly)
  --every-minutes N      Run every N minutes, 1-59 (useful for the demo)
  --log FILE             Log file passed to the report generator
  --output-dir DIR       Report directory passed to the report generator
  --show                 Show the installed project cron entry
  --remove               Remove only this project's cron entry
  --dry-run              Print the proposed crontab without installing it
  -h, --help             Show this help message

Examples:
  ./src/install_cron.sh --every-minutes 1
  ./src/install_cron.sh --schedule "0 * * * *"
  ./src/install_cron.sh --schedule "0 9 * * *"
  ./src/install_cron.sh --show
  ./src/install_cron.sh --remove
EOF
}

die() {
    printf 'Error: %s\n' "$1" >&2
    exit 2
}

resolve_path() {
    local path="$1"
    if [[ "$path" == /* ]]; then
        printf '%s\n' "$path"
    else
        printf '%s/%s\n' "$PROJECT_ROOT" "$path"
    fi
}

validate_schedule() {
    local -a fields
    read -r -a fields <<< "$SCHEDULE"

    (( ${#fields[@]} == 5 )) || die "cron schedule must contain exactly five fields"
    local field
    for field in "${fields[@]}"; do
        [[ "$field" =~ ^[0-9*,/-]+$ ]] || die "invalid cron field: $field"
    done
}

read_current_crontab() {
    if command -v crontab >/dev/null 2>&1; then
        crontab -l 2>/dev/null || true
    elif (( DRY_RUN )); then
        true
    else
        die "the crontab command is not available on this system"
    fi
}

without_project_entry() {
    grep -v -F "# $MARKER" || true
}

build_entry() {
    local cron_log="$PROJECT_ROOT/logs/cron.log"
    printf '%s /bin/bash %q --log %q --output-dir %q >> %q 2>&1 # %s\n' \
        "$SCHEDULE" "$GENERATOR" "$LOG_FILE" "$OUTPUT_DIR" "$cron_log" "$MARKER"
}

install_entry() {
    local current filtered entry updated
    current="$(read_current_crontab)"
    filtered="$(printf '%s\n' "$current" | without_project_entry)"
    entry="$(build_entry)"

    if [[ -n "$(printf '%s' "$filtered" | tr -d '[:space:]')" ]]; then
        updated="${filtered%$'\n'}"$'\n'"$entry"
    else
        updated="$entry"
    fi

    mkdir -p -- "$PROJECT_ROOT/logs" "$OUTPUT_DIR" || die "cannot create project log/report directories"
    chmod +x -- "$GENERATOR" 2>/dev/null || true

    if (( DRY_RUN )); then
        printf 'Dry run - proposed crontab:\n%s\n' "$updated"
        return
    fi

    printf '%s\n' "$updated" | crontab - || die "failed to install the cron entry"
    printf 'Cron entry installed successfully.\n'
    printf '%s\n' "$entry"
    printf 'Cron output will be appended to: %s/logs/cron.log\n' "$PROJECT_ROOT"
}

remove_entry() {
    local current filtered
    current="$(read_current_crontab)"
    filtered="$(printf '%s\n' "$current" | without_project_entry)"

    if (( DRY_RUN )); then
        printf 'Dry run - crontab after removal:\n%s\n' "$filtered"
        return
    fi

    if [[ -z "$(printf '%s' "$filtered" | tr -d '[:space:]')" ]]; then
        # An empty crontab is valid; this avoids leaving a blank entry behind.
        printf '' | crontab - || die "failed to remove the cron entry"
    else
        printf '%s\n' "$filtered" | crontab - || die "failed to remove the cron entry"
    fi
    printf 'Project cron entry removed. Other crontab entries were preserved.\n'
}

show_entry() {
    local current entry
    current="$(read_current_crontab)"
    entry="$(printf '%s\n' "$current" | grep -F "# $MARKER" || true)"
    if [[ -n "$entry" ]]; then
        printf '%s\n' "$entry"
    else
        printf 'No cron entry is installed for this project.\n'
    fi
}

while (( $# > 0 )); do
    case "$1" in
        --schedule)
            (( $# >= 2 )) || die "--schedule requires a five-field cron expression"
            SCHEDULE="$2"
            shift 2
            ;;
        --every-minutes)
            (( $# >= 2 )) || die "--every-minutes requires a number from 1 to 59"
            [[ "$2" =~ ^[0-9]+$ ]] && (( $2 >= 1 && $2 <= 59 )) || die "--every-minutes must be from 1 to 59"
            if (( $2 == 1 )); then
                SCHEDULE="* * * * *"
            else
                SCHEDULE="*/$2 * * * *"
            fi
            shift 2
            ;;
        --log)
            (( $# >= 2 )) || die "--log requires a file"
            LOG_FILE="$2"
            shift 2
            ;;
        --output-dir)
            (( $# >= 2 )) || die "--output-dir requires a directory"
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --show)
            ACTION="show"
            shift
            ;;
        --remove)
            ACTION="remove"
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option: $1"
            ;;
    esac
done

LOG_FILE="$(resolve_path "$LOG_FILE")"
OUTPUT_DIR="$(resolve_path "$OUTPUT_DIR")"

case "$ACTION" in
    install)
        validate_schedule
        [[ -f "$GENERATOR" ]] || die "report generator not found: $GENERATOR"
        install_entry
        ;;
    remove)
        remove_entry
        ;;
    show)
        show_entry
        ;;
esac
