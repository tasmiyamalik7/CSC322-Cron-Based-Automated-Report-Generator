# Cron-Based Automated Report Generator

**Course:** CSC322 Operating Systems  
**Project No.:** 34  
**Group Members:** Tasmiya Malik (FA24-BCS-121) and Moomna Taskeen (FA24-BCS-050)  
**Submitted to:** Ms. Manahil

## Overview

The final project report (docs/Project_Report.pdf, 20 pages) includes the COMSATS logo, contents, requirement traceability, architecture/data-flow diagrams, implementation and security/reliability sections, 8 terminal-output screenshots from the 19 December 2026 verification runs, testing results, limitations and references.

This Bash project automatically monitors a Linux system and generates timestamped health reports. It collects CPU, memory, disk, load-average, uptime, and process information; analyses a log file with `sed` and `awk`; stores readings in a CSV history file; calculates trends using Bash arrays; evaluates warning thresholds; and archives each report by year and month.

The report generator can be run manually for testing or scheduled with cron for automatic execution.

## Screenshots

### Manual report generation

![Manual report generation](docs/screenshots/02_manual_run.png)

### Log analysis

![Log analysis](docs/screenshots/04_log_analysis.png)

### Cron schedule

![Cron schedule](docs/screenshots/06_cron_schedule.png)

### System architecture

![System architecture](docs/architecture_diagram.png)

## Features

- CPU usage calculated from two `/proc/stat` samples
- Memory usage calculated from `/proc/meminfo`
- Disk usage obtained with `df`
- Load average, uptime, process count, and top processes
- Log severity counts: `INFO`, `WARNING`, `ERROR`, `CRITICAL/FATAL`, and `DEBUG`
- HTTP status-class counts: 2xx, 3xx, 4xx, and 5xx
- Top client IP addresses
- Most frequent and most recent error messages
- CSV history of previous readings
- Trend averages and direction calculated with Bash arrays
- Configurable CPU, memory, disk, and error thresholds
- Timestamped report archive organised as `reports/YYYY/MM/`
- `latest.txt` copy for quick access
- One-line CSV summary for every report
- Retention policy for deleting old archived reports
- File locking to prevent overlapping cron runs
- Safe cron installer that preserves existing crontab entries and prevents duplicates
- Automated test suite with normal and edge cases

## Project Structure

```text
Cron_Based_Automated_Report_Generator/
├── README.md
├── config/
│   └── report.conf.example
├── docs/
│   ├── System_Design.pdf
│   ├── Project_Report.pdf
│   ├── architecture_diagram.png
│   ├── data_flow_diagram.png
│   ├── comsats_logo.jpg
│   ├── screenshots/          (8 verification screenshots)
│   └── test_results.txt
├── sample_logs/
│   ├── system.log
│   └── access.log
├── sample_output/
│   ├── latest.txt
│   ├── history.csv
│   └── YYYY/MM/report_*.txt
├── src/
│   ├── report_generator.sh
│   └── install_cron.sh
└── tests/
    └── run_tests.sh
```

## Requirements

- Linux
- Bash
- Standard utilities: `awk`, `sed`, `grep`, `sort`, `uniq`, `df`, `ps`, `find`, and `date`
- `flock` is recommended for locking; a directory-lock fallback is included
- `crontab` is required only for scheduled execution

## Quick Start

From the project directory, make the scripts executable:

```bash
chmod +x src/report_generator.sh src/install_cron.sh tests/run_tests.sh
```

Generate a report using the supplied sample log:

```bash
./src/report_generator.sh --log sample_logs/system.log
```

The command prints the report status and the locations of:

- the timestamped archived report;
- the CSV summary; and
- `reports/latest.txt`.

Display the latest report:

```bash
cat reports/latest.txt
```

## Configuration

Copy the example configuration if you want to change thresholds or paths:

```bash
cp config/report.conf.example config/report.conf
./src/report_generator.sh --config config/report.conf
```

Important settings include:

| Setting | Purpose | Default |
|---|---|---:|
| `LOG_FILE` | Log file to analyse | Sample/system log |
| `OUTPUT_DIR` | Report archive directory | `reports` |
| `HISTORY_FILE` | CSV trend history | `reports/history.csv` |
| `CPU_THRESHOLD` | CPU warning threshold | 85% |
| `MEMORY_THRESHOLD` | Memory warning threshold | 90% |
| `DISK_THRESHOLD` | Disk warning threshold | 90% |
| `ERROR_THRESHOLD` | Error-count warning threshold | 10 |
| `RETENTION_DAYS` | Days to retain archived reports | 30 |
| `TREND_POINTS` | Recent readings used for trends | 10 |

Command-line options override configuration-file values. Run the following for all options:

```bash
./src/report_generator.sh --help
```

## Scheduling with Cron

Install a one-minute schedule for demonstration:

```bash
./src/install_cron.sh --every-minutes 1
```

Show the installed project entry:

```bash
./src/install_cron.sh --show
crontab -l
```

Install an hourly schedule:

```bash
./src/install_cron.sh --schedule "0 * * * *"
```

Install a daily schedule at 9:00 AM:

```bash
./src/install_cron.sh --schedule "0 9 * * *"
```

Remove only this project's cron entry:

```bash
./src/install_cron.sh --remove
```

The installer uses absolute paths because cron runs with a limited environment and does not start in the project directory. Cron output is appended to `logs/cron.log`.

## Running Tests

```bash
./tests/run_tests.sh
```

The test suite uses temporary directories and a isolated test `crontab` command. It does not modify the user's real crontab. It verifies report generation, known log counts, trend history, missing-log handling, invalid thresholds, retention, locking, and cron installation/removal.

## Exit Codes

| Code | Meaning |
|---:|---|
| 0 | Report generated successfully; warnings may be included |
| 2 | Invalid option or configuration value |
| 3 | Another report generator is already running |
| 4 | Required output could not be created |

## Notes for Demonstration

1. Run the generator manually and display `reports/latest.txt`.
2. Show the timestamped report inside `reports/YYYY/MM/`.
3. Install the one-minute cron schedule.
4. Wait for the next minute and show the newly archived report.
5. Display the entry with `crontab -l`.
6. Change the schedule to hourly or remove it after the demonstration.
