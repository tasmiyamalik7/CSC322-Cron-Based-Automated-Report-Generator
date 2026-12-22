# Cron-Based Automated Report Generator

**Course:** CSC322 Operating Systems  
**Project No.:** 34  
**Group Members:** Tasmiya Malik (FA24-BCS-121) and Moomna Taskeen (FA24-BCS-050)  
**Submitted to:** Ms. Manahil  
**GitHub Repository:** https://github.com/tasmiyamalik7/CSC322-Cron-Based-Automated-Report-Generator

## Overview

The project report (docs/Project_Report.pdf) includes the COMSATS logo, contents, requirement traceability, architecture/data-flow diagrams, implementation, VMware Ubuntu terminal screenshots, testing results, limitations and references.

This Bash project automatically monitors a Linux system and generates timestamped health reports. It collects CPU, memory, disk, load-average, uptime, and process information; analyses a log file with `sed` and `awk`; stores readings in a CSV history file; calculates trends using Bash arrays; evaluates warning thresholds; and archives each report by year and month.

The report generator can be run manually for testing or scheduled with cron for automatic execution.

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
│   ├── screenshots/          (8 VMware Ubuntu terminal screenshots)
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

## How It Works

Every run of `src/report_generator.sh` follows the same pipeline:

1. **Collect system metrics.** CPU usage is calculated from two `/proc/stat` samples taken one second apart, memory from `/proc/meminfo`, disk usage from `df`, and load average, uptime and process information from `/proc` and `ps`.
2. **Analyse the log file.** `sed` and `awk` count severity levels (`INFO`, `WARNING`, `ERROR`, `CRITICAL/FATAL`, `DEBUG`), HTTP status classes (2xx–5xx), the top client IP addresses, and the most frequent and most recent error messages.
3. **Record history.** One CSV row per run is appended to `reports/history.csv`, so readings accumulate over time.
4. **Calculate trends.** The most recent readings (10 by default) are loaded into Bash arrays; the generator reports the average and whether each metric is rising, falling or stable.
5. **Evaluate alerts.** CPU, memory, disk and error counts are compared with configurable thresholds. Breaches are written into the report as `WARNING`/`CRITICAL` alerts; the run still exits successfully so cron scheduling is never broken by a warning.
6. **Archive the report.** A timestamped text report and a one-line CSV summary are stored under `reports/YYYY/MM/`, and `reports/latest.txt` always holds the newest report for quick viewing.
7. **Apply retention.** Archived reports older than `RETENTION_DAYS` (30 by default) are deleted automatically.

A lock file prevents two runs from overlapping — important when cron fires every minute and a run takes longer than expected. If the log file is missing, the generator still produces a metrics report and records a clear warning instead of crashing. The configuration file is parsed as plain `KEY=value` data and is never executed as shell code, so a bad config cannot run arbitrary commands.

## Report Format

Each archived report is plain text with clearly labelled sections:

```text
============================================================
 Cron-Based Automated Report Generator
 Generated: 2026-12-19 21:17:03
 Host: tasmiya-VMware-Virtual-Platform
============================================================
SYSTEM METRICS
  CPU usage      : 12.40%
  Memory usage   : 46.15%  (used / total)
  Disk usage (/) : 38%
  Load average   : 0.21 0.18 0.12
  Uptime         : ...
  Processes      : ...
LOG ANALYSIS (sample_logs/system.log)
  INFO / WARNING / ERROR / CRITICAL / DEBUG counts
  HTTP status classes, top client IPs, top errors
TRENDS (last 10 readings)
  CPU average and direction, memory average and direction, ...
ALERTS
  OK / WARNING / CRITICAL lines for every threshold checked
============================================================
```

`reports/history.csv` keeps one row per run (timestamp, CPU, memory, disk, error count), which makes the readings easy to open in a spreadsheet or plot later.

## Command-Line Options

```text
./src/report_generator.sh [--log FILE] [--config FILE] [--output-dir DIR]
                          [--cpu-threshold N] [--memory-threshold N]
                          [--disk-threshold N] [--error-threshold N]
                          [--retention-days N] [--trend-points N] [--help]

./src/install_cron.sh [--every-minutes N | --schedule "MIN HOUR DOM MON DOW"]
                      [--show] [--dry-run] [--remove] [--help]
```

Command-line options override configuration-file values, which override the built-in defaults. `--dry-run` previews the exact crontab line without installing it.

## Troubleshooting

| Problem | Cause and fix |
|---|---|
| `Permission denied` when running a script | Scripts lost their execute bit after copying. Run `chmod +x src/*.sh tests/*.sh`. |
| Cron job installed but no reports appear | Check `logs/cron.log` for errors; cron uses absolute paths, so re-run the installer if the project folder was moved. |
| Report says the log file is missing | The `--log` path is wrong or the file was rotated. The metrics report is still generated; fix the path in the config or command. |
| Exit code 3 | Another run is in progress and holds the lock. Wait for it to finish; overlapping runs are blocked on purpose. |
| Threshold rejected as invalid | Thresholds must be numbers between 0 and 100 (error threshold: non-negative). Fix the config value. |
| Old reports are not deleted | Retention only removes archived reports older than `RETENTION_DAYS`; `history.csv` is kept deliberately. |

## Documentation

- `docs/Project_Report.pdf` — the complete, well-structured project report: abstract, introduction, objectives and requirement traceability, system design with architecture and data-flow diagrams, implementation, security and error handling, running guide, results with VMware Ubuntu terminal screenshots, testing (27 automated checks), limitations, conclusion, the GitHub repository section, references and a command summary.
- `docs/System_Design.pdf` — design document with diagrams.
- `docs/screenshots/` — terminal screenshots from real runs in VMware Ubuntu.
- `docs/test_results.txt` — recorded output of the automated test suite.

## Authors

- **Tasmiya Malik** — FA24-BCS-121 ([@tasmiyamalik7](https://github.com/tasmiyamalik7))
- **Moomna Taskeen** — FA24-BCS-050 ([@Moomna-taskeen](https://github.com/Moomna-taskeen))

COMSATS University Islamabad, Department of Computer Science, Class BCS-5A.  
Course: CSC322 Operating Systems (Project 34), submitted to Ms. Manahil.
