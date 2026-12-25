#!/bin/bash
# ==============================================================================
# FILE        : run_pipeline.sh
# LANGUAGE    : Bash (Linux/Unix shell scripting)
# PROJECT     : FPGA UART Verification Pipeline
# PURPOSE     : ONE command to run the entire pipeline end-to-end
#
# WHAT THIS FILE DOES (plain English):
#   This is the "manager" script that runs everything in the right order.
#   Instead of typing 5 separate commands, you type ONE command:
#       bash bash/run_pipeline.sh
#   ...and Bash automatically:
#       1. Creates a timestamped folder for this run's output
#       2. Runs Tcl -> compiles your Verilog in Quartus
#       3. Runs Python parse_reports.py -> converts Quartus reports to JSON
#       4. Runs Python uart_live_test.py -> tests the real board over serial
#       5. Runs Perl aggregate_report.pl -> builds the master summary table
#       6. Archives all outputs neatly into the timestamped folder
#
#   This end-to-end automation is called a "regression pipeline" in industry.
#   Firmware/verification teams run scripts exactly like this in their CI
#   (Continuous Integration) systems -- every time code changes, the pipeline
#   runs automatically and reports whether the design still passes.
#
# PREREQUISITES:
#   - Quartus II 13.0 installed, quartus_sh on your PATH
#   - Python 3 with pyserial installed
#   - Perl 5 installed (comes standard on Linux; on Windows: use Strawberry Perl)
#   - DE2-115 board connected, powered on, and already programmed with .sof
#     (or let this script program it -- see OPTIONAL step below)
#
# HOW TO RUN:
#   On Linux/Mac/WSL:
#     cd E:/krishna/fpga_uart_pipeline
#     bash bash/run_pipeline.sh
#
#   On Windows (Git Bash or WSL):
#     Same command above
#
#   With options:
#     bash bash/run_pipeline.sh --port COM4 --baud 9600 --skip-uart
#
# OPTIONS:
#   --port PORT      Serial port for UART test (default: COM3)
#   --baud BAUD      Baud rate (default: 9600)
#   --skip-tcl       Skip Quartus compilation (use when board already programmed)
#   --skip-uart      Skip live hardware test (use when board not connected)
#   --skip-perl      Skip aggregation (use when running compilation only)
#
# OUTPUT:
#   runs/YYYY-MM-DD_HH-MM-SS/   <- All outputs for this run archived here
#   logs/master_report_*.txt    <- Master regression report (all runs)
#
# INTERVIEW TIP:
#   "I orchestrated the entire verification pipeline with a Bash script --
#    synthesis, report parsing, hardware-in-the-loop testing, and regression
#    aggregation all triggered by one command. This is structurally identical
#    to how embedded CI pipelines work: build -> flash -> test -> report."
# ==============================================================================

# ==============================================================================
# SECTION 1: Shell safety settings
# ==============================================================================
# Best practice: always put these three lines at the top of any Bash script.
# They make the script fail loudly on errors rather than silently continuing.

set -e          # Exit immediately if any command returns a non-zero (error) status
set -u          # Treat unset variables as errors (catches typos in variable names)
set -o pipefail # If any command in a pipeline fails, the whole pipeline fails
                # (Without this: "false | true" would succeed, hiding the failure)

# ==============================================================================
# SECTION 2: Configuration variables
# ==============================================================================

# Get the directory where this script lives, then navigate to project root
# This makes the script work regardless of where you call it from.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Default settings (can be overridden by command-line flags)
SERIAL_PORT="COM3"
BAUD_RATE="9600"
BURST_SIZE="10"
SKIP_TCL=false
SKIP_UART=false
SKIP_PERL=false
DEMO_MODE=false

# Quartus installation path -- adjust this to where you installed Quartus II 13.0
# On Windows: typically C:\altera\13.0\quartus\bin
# On Linux:   typically /opt/altera/13.0/quartus/bin
QUARTUS_BIN="${QUARTUS_BIN:-C:/altera/13.0/quartus/bin}"

# ==============================================================================
# SECTION 3: Parse command-line flags
# ==============================================================================
# This while loop reads --flag value pairs from the command line.
# "$@" means "all arguments passed to this script."

while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --port)       SERIAL_PORT="$2"; shift 2;;
        --baud)       BAUD_RATE="$2";   shift 2;;
        --burst-size) BURST_SIZE="$2";  shift 2;;
        --skip-tcl)   SKIP_TCL=true;    shift;;
        --skip-uart)  SKIP_UART=true;   shift;;
        --skip-perl)  SKIP_PERL=true;   shift;;
        --demo)       DEMO_MODE=true; SKIP_TCL=true; shift;;
        --quartus-bin) QUARTUS_BIN="$2"; shift 2;;
        -h|--help)
            echo "Usage: $0 [--port COM3] [--baud 9600] [--demo] [--skip-tcl] [--skip-uart] [--skip-perl]"
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown argument: $1"
            echo "Use --help for usage information."
            exit 1
            ;;
    esac
done

# ==============================================================================
# SECTION 4: Helper functions
# ==============================================================================

# ANSI color codes -- make terminal output easier to read
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
RESET='\033[0m'

# Print a section banner so you can see where each stage starts in the terminal
print_banner() {
    local title="$1"
    echo ""
    echo -e "${BLUE}${BOLD}================================================================${RESET}"
    echo -e "${BLUE}${BOLD}  $title${RESET}"
    echo -e "${BLUE}${BOLD}================================================================${RESET}"
}

# Print success/failure status
print_status() {
    local label="$1"
    local status="$2"
    if [[ "$status" == "PASS" || "$status" == "OK" || "$status" == "DONE" ]]; then
        echo -e "  ${GREEN}[OK] $label: $status${RESET}"
    else
        echo -e "  ${RED}[FAIL] $label: $status${RESET}"
    fi
}

# ==============================================================================
# SECTION 5: Pre-flight checks
# ==============================================================================
# Before running anything, verify that required tools exist.
# "command -v" returns 0 (success) if the command exists, 1 if not.

print_banner "PRE-FLIGHT CHECKS"

check_tool() {
    local tool="$1"
    local install_hint="$2"
    if command -v "$tool" &>/dev/null; then
        print_status "$tool found" "OK"
    else
        echo -e "  ${RED}[FAIL] $tool NOT FOUND${RESET}"
        echo "    Install hint: $install_hint"
        return 1
    fi
}

ALL_CHECKS_PASS=true

# Find a working Python executable (skips broken Windows Store stubs)
PYTHON_CMD=""
for candidate in python python3 py; do
    if command -v "$candidate" &>/dev/null; then
        if "$candidate" -c "import sys; sys.exit(0)" &>/dev/null 2>&1; then
            PYTHON_CMD="$candidate"
            break
        fi
    fi
done

if [[ -n "$PYTHON_CMD" ]]; then
    print_status "Python found ($PYTHON_CMD: $($PYTHON_CMD --version 2>&1))" "OK"
else
    echo -e "  ${RED}[FAIL] Python NOT FOUND or not working${RESET}"
    echo "    Install hint: Install Python 3 from python.org"
    ALL_CHECKS_PASS=false
fi

# Check for Perl
check_tool "perl" "Install Strawberry Perl (Windows) or use system Perl (Linux)" || \
    ALL_CHECKS_PASS=false

# Check for quartus_sh (only if not skipping Tcl stage)
if [[ "$SKIP_TCL" == false ]]; then
    if command -v quartus_sh &>/dev/null; then
        print_status "quartus_sh found" "OK"
    elif [[ -f "$QUARTUS_BIN/quartus_sh" ]] || [[ -f "$QUARTUS_BIN/quartus_sh.exe" ]]; then
        export PATH="$QUARTUS_BIN:$PATH"
        print_status "quartus_sh found (via QUARTUS_BIN)" "OK"
    else
        echo -e "  ${YELLOW}[!] quartus_sh not found in PATH or QUARTUS_BIN${RESET}"
        echo "    Set QUARTUS_BIN env var to your Quartus bin directory, or use --skip-tcl"
        echo "    Example: export QUARTUS_BIN='C:/altera/13.0/quartus/bin'"
        ALL_CHECKS_PASS=false
    fi
fi

if [[ "$ALL_CHECKS_PASS" == false ]]; then
    echo -e "\n${RED}Pre-flight checks failed. Fix the above issues and re-run.${RESET}"
    exit 1
fi

echo ""
echo -e "${GREEN}All pre-flight checks passed.${RESET}"

# ==============================================================================
# SECTION 6: Create timestamped run directory
# ==============================================================================

RUN_TIMESTAMP="$(date +%Y-%m-%d_%H-%M-%S)"
RUN_DIR="$PROJECT_ROOT/runs/$RUN_TIMESTAMP"

mkdir -p "$RUN_DIR"
mkdir -p "$PROJECT_ROOT/logs"
mkdir -p "$PROJECT_ROOT/output_files"

echo ""
echo -e "  Run ID    : ${BOLD}$RUN_TIMESTAMP${RESET}"
echo -e "  Run dir   : $RUN_DIR"
echo -e "  Log dir   : $PROJECT_ROOT/logs"

# ==============================================================================
# STAGE 1: Tcl -> Run Quartus compilation
# ==============================================================================

STAGE1_STATUS="SKIPPED"

if [[ "$SKIP_TCL" == false ]]; then
    print_banner "STAGE 1: Quartus Compilation (Tcl)"
    
    echo "  Running: quartus_sh -t tcl/run_flow.tcl"
    echo "  This will take 2-5 minutes for a small design."
    echo ""
    
    # Change to project root for the Tcl script (it uses relative paths)
    cd "$PROJECT_ROOT"
    
    # Run the Tcl script; capture exit code without triggering set -e
    set +e    # Temporarily disable exit-on-error
    quartus_sh -t tcl/run_flow.tcl 2>&1 | tee "$RUN_DIR/tcl_output.log"
    TCL_EXIT_CODE=$?
    set -e    # Re-enable exit-on-error
    
    if [[ $TCL_EXIT_CODE -eq 0 ]]; then
        STAGE1_STATUS="PASS"
        print_status "Quartus compilation" "PASS"
    else
        STAGE1_STATUS="FAIL"
        echo -e "  ${RED}[FAIL] Quartus compilation FAILED (exit code $TCL_EXIT_CODE)${RESET}"
        echo "    Check: $RUN_DIR/tcl_output.log for details"
        echo "    Common causes:"
        echo "      - Verilog syntax error"
        echo "      - Wrong pin number in the Tcl script"
        echo "      - Quartus not finding the source file"
        # We continue anyway so the report still aggregates what we have
    fi
    
    # Copy Quartus output files to run archive
    if ls "$PROJECT_ROOT/output_files/"*.rpt &>/dev/null 2>&1; then
        cp "$PROJECT_ROOT/output_files/"*.rpt "$RUN_DIR/" 2>/dev/null || true
        echo "  Report files archived to: $RUN_DIR"
    fi
    
else
    print_banner "STAGE 1: Quartus Compilation (SKIPPED -- --skip-tcl)"
fi

# ==============================================================================
# STAGE 2: Python -> Parse Quartus reports
# ==============================================================================

STAGE2_STATUS="SKIPPED"

print_banner "STAGE 2: Report Parsing (Python)"

echo "  Running: $PYTHON_CMD python/parse_reports.py"

set +e
if [[ "$DEMO_MODE" == true ]]; then
    $PYTHON_CMD "$PROJECT_ROOT/python/parse_reports.py" --demo \
        --log-dir     "$PROJECT_ROOT/logs" \
        --out-files-dir "$PROJECT_ROOT/output_files" \
        --out-dir     "$PROJECT_ROOT/logs" \
        2>&1 | tee "$RUN_DIR/parse_output.log"
else
    $PYTHON_CMD "$PROJECT_ROOT/python/parse_reports.py" \
        --log-dir     "$PROJECT_ROOT/logs" \
        --out-files-dir "$PROJECT_ROOT/output_files" \
        --out-dir     "$PROJECT_ROOT/logs" \
        2>&1 | tee "$RUN_DIR/parse_output.log"
fi
PARSE_EXIT_CODE=$?
set -e

if [[ $PARSE_EXIT_CODE -eq 0 ]]; then
    STAGE2_STATUS="PASS"
    print_status "Report parsing" "PASS"
else
    STAGE2_STATUS="FAIL"
    echo -e "  ${YELLOW}[!] Report parsing had issues (check log above)${RESET}"
    echo "    If no synthesis runs exist yet, this is expected."
fi

# ==============================================================================
# STAGE 3: Python -> Live UART hardware test
# ==============================================================================

STAGE3_STATUS="SKIPPED"

if [[ "$SKIP_UART" == false ]]; then
    print_banner "STAGE 3: Live UART Hardware Test (Python)"
    
    if [[ "$DEMO_MODE" == true ]]; then
        echo "  [DEMO MODE] Running UART live test in simulation demo mode..."
        echo "  Running: $PYTHON_CMD python/uart_live_test.py --demo"
        
        set +e
        $PYTHON_CMD "$PROJECT_ROOT/python/uart_live_test.py" --demo \
            --burst-size "$BURST_SIZE" \
            --log-dir    "$PROJECT_ROOT/logs" \
            2>&1 | tee "$RUN_DIR/uart_test_output.log"
        UART_EXIT_CODE=$?
        set -e
    else
        echo -e "  ${YELLOW}ACTION REQUIRED before proceeding:${RESET}"
        echo "  1. Make sure the DE2-115 board is powered ON"
        echo "  2. Make sure the RS-232 cable is connected (DE2 DB9 -> PC/adapter)"
        echo "  3. Make sure the board has the uart_top.sof loaded"
        echo "     (either by previous Tcl stage, or manually via Quartus Programmer)"
        echo "  4. The board's LEDR0 (LED[0]) should be blinking -- that's the heartbeat"
        echo ""
        echo "  Press ENTER to start the UART test, or Ctrl+C to skip..."
        read -r  # Wait for Enter key (or skip with Ctrl+C)
        
        echo "  Running: $PYTHON_CMD python/uart_live_test.py --port $SERIAL_PORT --baud $BAUD_RATE"
        
        set +e
        $PYTHON_CMD "$PROJECT_ROOT/python/uart_live_test.py" \
            --port       "$SERIAL_PORT" \
            --baud       "$BAUD_RATE" \
            --burst-size "$BURST_SIZE" \
            --log-dir    "$PROJECT_ROOT/logs" \
            2>&1 | tee "$RUN_DIR/uart_test_output.log"
        UART_EXIT_CODE=$?
        set -e
    fi
    
    if [[ $UART_EXIT_CODE -eq 0 ]]; then
        STAGE3_STATUS="PASS"
        print_status "UART live test" "PASS"
    else
        STAGE3_STATUS="FAIL"
        echo -e "  ${RED}[FAIL] UART test failed (exit code $UART_EXIT_CODE)${RESET}"
        echo "    Common causes:"
        echo "      - Wrong --port (check Device Manager for correct COM number)"
        echo "      - Board not programmed with the UART design"
        echo "      - No RS-232 cable connected"
        echo "      - Another program using the COM port"
    fi
else
    print_banner "STAGE 3: UART Hardware Test (SKIPPED -- --skip-uart)"
fi

# ==============================================================================
# STAGE 4: Perl -> Aggregate all run results
# ==============================================================================

STAGE4_STATUS="SKIPPED"

if [[ "$SKIP_PERL" == false ]]; then
    print_banner "STAGE 4: Regression Aggregation (Perl)"
    
    echo "  Running: perl perl/aggregate_report.pl"
    
    set +e
    perl "$PROJECT_ROOT/perl/aggregate_report.pl" \
        --log-dir    "$PROJECT_ROOT/logs" \
        --output-dir "$PROJECT_ROOT/logs" \
        2>&1 | tee "$RUN_DIR/perl_output.log"
    PERL_EXIT_CODE=$?
    set -e
    
    if [[ $PERL_EXIT_CODE -eq 0 ]]; then
        STAGE4_STATUS="PASS"
        print_status "Regression aggregation" "PASS"
    else
        STAGE4_STATUS="FAIL"
        echo -e "  ${RED}[FAIL] Perl aggregation failed (exit code $PERL_EXIT_CODE)${RESET}"
        echo "    Check: $RUN_DIR/perl_output.log"
    fi
else
    print_banner "STAGE 4: Aggregation (SKIPPED -- --skip-perl)"
fi

# ==============================================================================
# SECTION 7: Archive this run
# ==============================================================================

print_banner "ARCHIVING RUN: $RUN_TIMESTAMP"

# Copy all log files for this run into the run directory for permanent record
cp "$PROJECT_ROOT/logs/"*"$RUN_TIMESTAMP"* "$RUN_DIR/" 2>/dev/null || true
cp "$PROJECT_ROOT/logs/parsed_"*            "$RUN_DIR/" 2>/dev/null || true

# Write a run manifest file (what was done, what options were used)
cat > "$RUN_DIR/run_manifest.txt" << EOF
RUN MANIFEST
============
Run ID         : $RUN_TIMESTAMP
Serial Port    : $SERIAL_PORT
Baud Rate      : $BAUD_RATE

STAGE RESULTS:
  Stage 1 (Tcl/Quartus) : $STAGE1_STATUS
  Stage 2 (Python Parse): $STAGE2_STATUS
  Stage 3 (Python UART) : $STAGE3_STATUS
  Stage 4 (Perl Agg)    : $STAGE4_STATUS

FILES IN THIS RUN DIRECTORY:
$(ls "$RUN_DIR" 2>/dev/null | sed 's/^/  /')
EOF

cat "$RUN_DIR/run_manifest.txt"

# ==============================================================================
# SECTION 8: Final summary
# ==============================================================================

print_banner "PIPELINE COMPLETE"

echo ""
echo -e "  Stage 1 -- Quartus Tcl   : ${BOLD}$STAGE1_STATUS${RESET}"
echo -e "  Stage 2 -- Python Parse  : ${BOLD}$STAGE2_STATUS${RESET}"
echo -e "  Stage 3 -- Python UART   : ${BOLD}$STAGE3_STATUS${RESET}"
echo -e "  Stage 4 -- Perl Aggregate: ${BOLD}$STAGE4_STATUS${RESET}"
echo ""
echo "  Run archive  : $RUN_DIR"
echo "  All logs     : $PROJECT_ROOT/logs/"
echo ""

# Find the most recent master report
LATEST_REPORT="$(ls -t "$PROJECT_ROOT/logs/"master_report_*.txt 2>/dev/null | head -1)"
if [[ -n "$LATEST_REPORT" ]]; then
    echo -e "  ${GREEN}Master regression report: $LATEST_REPORT${RESET}"
    echo ""
    echo "  ---- REPORT PREVIEW (last 20 lines) ----"
    tail -20 "$LATEST_REPORT"
fi

echo ""
echo -e "${GREEN}${BOLD}Pipeline finished. All done.${RESET}"
