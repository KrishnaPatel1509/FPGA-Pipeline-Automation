#!/usr/bin/env python3
"""
================================================================================
FILE        : parse_reports.py
LANGUAGE    : Python 3
PROJECT     : FPGA UART Verification Pipeline
PURPOSE     : Parse Quartus .rpt files -> clean JSON; also create demo JSON

WHAT THIS FILE DOES:
    Reads the messy text reports Quartus produces after compilation and
    extracts the numbers you care about:
      - Did timing PASS or FAIL?
      - Worst-case slack (ns) -- the timing safety margin
      - Logic elements (LUTs) used

    Writes one clean JSON file per synthesis run, which Perl reads later.

HOW TO RUN:
    # Normal (reads real Quartus reports):
    python python/parse_reports.py --log-dir logs --out-files-dir output_files

    # Demo mode (creates fake JSON so Perl has something to aggregate):
    python python/parse_reports.py --demo

INPUT:
    logs/run_summary_*.txt          <- Written by run_flow.tcl
    output_files/uart_project.sta.rpt  <- Quartus timing report
    output_files/uart_project.fit.rpt  <- Quartus resource report

OUTPUT:
    logs/parsed_<timestamp>.json    <- Read by Perl aggregate_report.pl
================================================================================
"""

import os
import re
import json
import glob
import argparse
import sys
from datetime import datetime


# ==============================================================================
# Path resolution -- works regardless of where script is called from
# ==============================================================================
_THIS_FILE     = os.path.abspath(__file__)
_PYTHON_DIR    = os.path.dirname(_THIS_FILE)
_PROJECT_ROOT  = os.path.dirname(_PYTHON_DIR)
_DEFAULT_LOG   = os.path.join(_PROJECT_ROOT, "logs")
_DEFAULT_RPT   = os.path.join(_PROJECT_ROOT, "output_files")


# ==============================================================================
# SECTION 1: Argument parsing
# ==============================================================================

def parse_args():
    parser = argparse.ArgumentParser(
        description="Parse Quartus II report files into JSON for Perl aggregation",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
EXAMPLES:
  # Parse real Quartus reports:
  python parse_reports.py --log-dir logs --out-files-dir output_files

  # Demo mode -- generate fake JSON without running Quartus:
  python parse_reports.py --demo
        """
    )
    parser.add_argument(
        "--log-dir",
        default=_DEFAULT_LOG,
        help=f"Directory containing run_summary_*.txt from Tcl (default: {_DEFAULT_LOG})"
    )
    parser.add_argument(
        "--out-files-dir",
        default=_DEFAULT_RPT,
        help=f"Directory with Quartus .rpt files (default: {_DEFAULT_RPT})"
    )
    parser.add_argument(
        "--out-dir",
        default=_DEFAULT_LOG,
        help=f"Where to write parsed JSON files (default: {_DEFAULT_LOG})"
    )
    parser.add_argument(
        "--demo",
        action="store_true",
        default=False,
        help=(
            "DEMO MODE: create a realistic fake parsed_*.json without needing "
            "real Quartus .rpt files. Use when Quartus has not been run yet."
        )
    )
    return parser.parse_args()


# ==============================================================================
# SECTION 2: Parse the Tcl-generated run_summary_*.txt
# ==============================================================================

def parse_tcl_summary(filepath: str) -> dict:
    """
    Read a key=value text file written by run_flow.tcl.

    Example input:
        TIMESTAMP=2026-10-03_15-00-00
        COMPILE_STATUS=PASS
        TIMING_STATUS=PASS
        WORST_SLACK_NS=8.234
        LUT_COUNT=342

    Returns a plain dict {key: value_string}.
    """
    result = {}
    if not os.path.exists(filepath):
        print(f"  [WARNING] Summary file not found: {filepath}")
        return result

    with open(filepath, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            if "=" in line:
                key, value = line.split("=", 1)
                result[key.strip()] = value.strip()
    return result


# ==============================================================================
# SECTION 3: Parse Quartus STA timing report (.sta.rpt)
# ==============================================================================

def parse_sta_report(filepath: str) -> dict:
    """
    Extract worst-case setup slack and Fmax from Quartus timing report.

    The .sta.rpt file can be hundreds of pages long.
    We use regex to find the numbers we need.

    Key concept:
      Slack = (time budget for signal) - (actual signal propagation time)
      Positive slack -> PASS (signal arrives in time)
      Negative slack -> FAIL (signal arrives too late -> circuit will malfunction)
    """
    result = {
        "worst_slack_ns": None,
        "timing_status":  "UNKNOWN",
        "fmax_mhz":       None,
    }

    if not os.path.exists(filepath):
        print(f"  [INFO] STA report not found: {filepath}")
        return result

    with open(filepath, "r", encoding="utf-8", errors="replace") as f:
        content = f.read()

    # --- Slack extraction: try multiple patterns for different Quartus versions ---
    slack_patterns = [
        # TimeQuest format: "slack (MET) = 8.234" or "slack (VIOLATED) = -0.5"
        r"slack\s*\(\s*(?:MET|VIOLATED)\s*\)\s*=\s*([-\d.]+)",
        # Report summary format: "; 8.234 ;"
        r"Worst-case\s+setup\s+slack\s*[=:]\s*([-\d.]+)",
        # Plain: "Slack = 8.234"
        r"^\s*Slack\s*=\s*([-\d.]+)",
    ]

    all_slack_values = []
    for pattern in slack_patterns:
        matches = re.findall(pattern, content, re.IGNORECASE | re.MULTILINE)
        all_slack_values.extend([float(m) for m in matches])

    if all_slack_values:
        worst = min(all_slack_values)
        result["worst_slack_ns"] = worst
        result["timing_status"]  = "PASS" if worst >= 0 else "FAIL"

    # --- Fmax extraction ---
    fmax_match = re.search(
        r"Fmax\s*=\s*([\d.]+)\s*MHz",
        content, re.IGNORECASE
    )
    if fmax_match:
        result["fmax_mhz"] = float(fmax_match.group(1))

    return result


# ==============================================================================
# SECTION 4: Parse Quartus Fitter resource report (.fit.rpt)
# ==============================================================================

def parse_fit_report(filepath: str) -> dict:
    """
    Extract logic element usage from Quartus fitter report.

    Cyclone IV EP4CE115F29C7 has 114,480 LEs total.
    A simple UART uses around 300-500 LEs (~0.4%).
    Tracking this across runs lets you catch cases where a code change
    accidentally ballooned the design size.
    """
    result = {
        "lut_count":      None,
        "register_count": None,
        "total_le":       None,
        "le_utilization": None,
    }

    if not os.path.exists(filepath):
        print(f"  [INFO] FIT report not found: {filepath}")
        return result

    with open(filepath, "r", encoding="utf-8", errors="replace") as f:
        content = f.read()

    # Pattern: "; Total logic elements ; 342 / 114,480 ( 1 % )"
    le_match = re.search(
        r"Total logic elements\s*;\s*([\d,]+)\s*/\s*([\d,]+)",
        content, re.IGNORECASE
    )
    if le_match:
        used  = int(le_match.group(1).replace(",", ""))
        total = int(le_match.group(2).replace(",", ""))
        result["lut_count"]      = used
        result["total_le"]       = total
        result["le_utilization"] = round((used / total) * 100, 3) if total else None

    # Pattern: "; Total registers ; 128 ;"
    reg_match = re.search(
        r"Total registers\s*;\s*([\d,]+)",
        content, re.IGNORECASE
    )
    if reg_match:
        result["register_count"] = int(reg_match.group(1).replace(",", ""))

    return result


# ==============================================================================
# SECTION 5a: DEMO MODE -- create fake but realistic JSON
# ==============================================================================

def run_demo_mode(out_dir: str) -> None:
    """
    Write a fake parsed_*.json so Perl has something to aggregate
    without needing a real Quartus compilation.

    The fake data is realistic:
    - 50 MHz clock
    - Slack = +8.5 ns (comfortable positive slack -- PASS)
    - 342 LEs used out of 114,480 (0.3% utilization)
    This represents what you would actually see for a simple UART design.
    """
    os.makedirs(out_dir, exist_ok=True)
    timestamp = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")

    fake_result = {
        "timestamp":      timestamp,
        "project":        "uart_project",
        "device":         "EP4CE115F29C7",
        "demo_mode":      True,
        "compile_status": "PASS",
        "timing_status":  "PASS",
        "worst_slack_ns": 8.5,
        "fmax_mhz":       None,
        "lut_count":      342,
        "register_count": 128,
        "total_le":       114480,
        "le_utilization": 0.299,
        "source_summary": "demo_run",
        "note": (
            "Generated by parse_reports.py --demo. "
            "Run Quartus compilation to get real numbers."
        )
    }

    out_path = os.path.join(out_dir, f"parsed_{timestamp}.json")
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(fake_result, f, indent=2)

    print(f"[DEMO] Fake parsed JSON written to: {out_path}")
    print(f"       Timing:  PASS  (slack = +8.5 ns -- realistic for 50 MHz UART)")
    print(f"       LUTs:    342 / 114480 (0.3% utilization)")
    print(f"\nNext step: perl perl/aggregate_report.pl --log-dir logs")


# ==============================================================================
# SECTION 5b: REAL MODE -- parse actual Quartus reports
# ==============================================================================

def run_real_mode(args) -> None:
    """
    Find all run_summary_*.txt files from the Tcl script,
    parse each one plus its associated Quartus .rpt files,
    and write one merged JSON per run.
    """
    log_dir       = os.path.abspath(args.log_dir)
    out_files_dir = os.path.abspath(args.out_files_dir)
    out_dir       = os.path.abspath(args.out_dir)
    os.makedirs(out_dir, exist_ok=True)

    # Find all Tcl-generated summary files
    pattern       = os.path.join(log_dir, "run_summary_*.txt")
    summary_files = sorted(glob.glob(pattern))

    if not summary_files:
        print(f"[WARNING] No run_summary_*.txt files found in: {log_dir}")
        print("  This means the Tcl script (run_flow.tcl) has not been run yet,")
        print("  or it did not complete successfully.")
        print("  Use --demo flag to generate placeholder data:")
        print("  python parse_reports.py --demo")
        # Create a placeholder so downstream Perl script doesn't fail
        _write_placeholder(out_dir)
        return

    print(f"[INFO] Found {len(summary_files)} Tcl summary file(s) to process.")

    for summary_path in summary_files:
        fname = os.path.basename(summary_path)
        print(f"\n[INFO] Processing: {fname}")

        # 1. Parse Tcl summary (key=value pairs)
        tcl = parse_tcl_summary(summary_path)

        # 2. Parse Quartus .rpt files (timing + resources)
        sta_path = os.path.join(out_files_dir, "uart_project.sta.rpt")
        fit_path = os.path.join(out_files_dir, "uart_project.fit.rpt")
        timing   = parse_sta_report(sta_path)
        resource = parse_fit_report(fit_path)

        # 3. Merge: prefer direct .rpt parse, fall back to Tcl summary
        now_ts = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
        merged = {
            "timestamp":      tcl.get("TIMESTAMP", now_ts),
            "project":        tcl.get("PROJECT", "uart_project"),
            "device":         tcl.get("DEVICE", "EP4CE115F29C7"),
            "demo_mode":      False,
            "compile_status": tcl.get("COMPILE_STATUS", "UNKNOWN"),

            # Timing -- prefer .rpt over Tcl summary
            "timing_status": (
                timing["timing_status"]
                if timing["timing_status"] != "UNKNOWN"
                else tcl.get("TIMING_STATUS", "UNKNOWN")
            ),
            "worst_slack_ns": (
                timing["worst_slack_ns"]
                if timing["worst_slack_ns"] is not None
                else _safe_float(tcl.get("WORST_SLACK_NS"))
            ),
            "fmax_mhz":       timing.get("fmax_mhz"),

            # Resources -- prefer .rpt over Tcl summary
            "lut_count": (
                resource["lut_count"]
                if resource["lut_count"] is not None
                else _safe_int(tcl.get("LUT_COUNT"))
            ),
            "register_count": (
                resource["register_count"]
                if resource["register_count"] is not None
                else _safe_int(tcl.get("REGISTER_COUNT"))
            ),
            "total_le":       resource.get("total_le"),
            "le_utilization": resource.get("le_utilization"),

            "source_summary": fname,
        }

        # 4. Write JSON
        # Extract timestamp from filename for unique naming
        run_ts    = fname.replace("run_summary_", "").replace(".txt", "")
        json_path = os.path.join(out_dir, f"parsed_{run_ts}.json")

        with open(json_path, "w", encoding="utf-8") as f:
            json.dump(merged, f, indent=2)

        print(f"  -> {json_path}")
        print(f"     Compile : {merged['compile_status']}")
        print(f"     Timing  : {merged['timing_status']}  "
              f"(slack = {merged['worst_slack_ns']} ns)")
        print(f"     LUTs    : {merged['lut_count']}")

    print(f"\n[Done] All JSONs written to: {out_dir}")
    print("Next step: perl perl/aggregate_report.pl --log-dir logs")


def _write_placeholder(out_dir: str) -> None:
    """Write a minimal placeholder JSON so Perl doesn't crash on empty logs."""
    ts = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
    placeholder = {
        "timestamp":      ts,
        "project":        "uart_project",
        "device":         "EP4CE115F29C7",
        "demo_mode":      False,
        "compile_status": "NOT_RUN",
        "timing_status":  "NOT_RUN",
        "worst_slack_ns": None,
        "fmax_mhz":       None,
        "lut_count":      None,
        "register_count": None,
        "total_le":       None,
        "le_utilization": None,
        "source_summary": "placeholder",
    }
    path = os.path.join(out_dir, f"parsed_{ts}.json")
    os.makedirs(out_dir, exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(placeholder, f, indent=2)
    print(f"[INFO] Placeholder JSON written: {path}")


def _safe_float(val) -> float:
    """Convert string to float, return None on failure."""
    try:
        return float(val)
    except (TypeError, ValueError):
        return None


def _safe_int(val) -> int:
    """Convert string to int (removing commas), return None on failure."""
    try:
        return int(str(val).replace(",", ""))
    except (TypeError, ValueError):
        return None


# ==============================================================================
# Entry point
# ==============================================================================

if __name__ == "__main__":
    args = parse_args()

    if args.demo:
        print("[DEMO MODE] Creating fake parsed JSON without Quartus reports...")
        run_demo_mode(os.path.abspath(args.out_dir))
    else:
        run_real_mode(args)
