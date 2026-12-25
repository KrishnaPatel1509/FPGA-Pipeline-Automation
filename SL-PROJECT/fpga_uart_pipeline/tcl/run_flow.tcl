# ==============================================================================
# FILE        : run_flow.tcl
# LANGUAGE    : Tcl (Tool Command Language)
# PROJECT     : FPGA UART Verification Pipeline
# TOOL        : Quartus II 13.0  (run via quartus_sh -t run_flow.tcl)
# BOARD       : Altera DE2-115 -- Cyclone IV EP4CE115F29C7
#
# WHAT THIS FILE DOES (plain English):
#   This Tcl script replaces every mouse click you would normally make in
#   the Quartus GUI.  Instead of: File->Open Project -> Processing->Compile ->
#   Tools->TimeQuest, this script does ALL of that automatically, in order,
#   and saves the results to a log file your Python script can later read.
#
#   This is called "EDA flow automation" and is a real daily-use skill in
#   ASIC/FPGA design teams.  Every time a designer changes one line of RTL,
#   a Tcl script like this re-runs the entire compile automatically.
#
# HOW TO RUN (from your terminal/command prompt):
#   cd E:\krishna\fpga_uart_pipeline
#   quartus_sh -t tcl\run_flow.tcl
#
# OUTPUT FILES PRODUCED (read by Python parse_reports.py later):
#   output_files\uart_project.sta.rpt   <- timing analysis report (slack numbers)
#   output_files\uart_project.fit.rpt   <- fitter report (resource usage)
#   output_files\run_summary.txt        <- our own pass/fail summary
#
# INTERVIEW TIP:
#   "I used Quartus's Tcl API to fully automate the synthesis-to-timing flow.
#    This let me run N design variants overnight and collect timing metrics
#    without manual intervention -- same pattern used in production DV flows."
# ==============================================================================

# ------------------------------------------------------------------------------
# STEP 0: Setup -- define paths and project name
# ------------------------------------------------------------------------------
# In Tcl, "set" creates a variable. [file join ...] builds OS-correct paths.
# We keep these at the top so you can change the project name in ONE place.

set project_name  "uart_project"
set top_entity    "uart_top"
set device_part   "EP4CE115F29C7"    ;# Cyclone IV chip on DE2-115

# Dynamically resolve project directory
set script_dir [file dirname [file normalize [info script]]]
if {[file tail $script_dir] eq "tcl"} {
    set project_root [file dirname $script_dir]
} else {
    set project_root [pwd]
}

set src_file   [file normalize [file join $project_root "rtl" "uart_top.v"]]
set sdc_file   [file normalize [file join $project_root "constraints" "uart_project.sdc"]]
set out_dir    [file normalize [file join $project_root "output_files"]]
set log_dir    [file normalize [file join $project_root "logs"]]

# Create output/log directories if they do not exist
file mkdir $out_dir
file mkdir $log_dir

# Timestamp for this run -- used to name log files uniquely
# "clock seconds" gives Unix epoch; "clock format" makes it human readable
set timestamp [clock format [clock seconds] -format "%Y-%m-%d_%H-%M-%S"]

puts "================================================================"
puts " Quartus Automated Flow Starting: $timestamp"
puts " Project : $project_name"
puts " Device  : $device_part"
puts " Top     : $top_entity"
puts "================================================================"

# ------------------------------------------------------------------------------
# STEP 1: Load Quartus package
# ------------------------------------------------------------------------------
# Quartus exposes its Tcl API via a loadable package.
# "package require" is Tcl's equivalent of Python's "import".
# All commands like "project_open", "execute_flow" etc. come from this package.

package require ::quartus::project
package require ::quartus::flow
# ::quartus::report is optional in some Quartus 13 builds -- wrap in catch
catch { package require ::quartus::report }

# ------------------------------------------------------------------------------
# STEP 2: Create or Open the project
# ------------------------------------------------------------------------------
# If the project already exists (from a previous run), we open it.
# If it's brand new, we create it.
# "project_exists" returns 1 (true) or 0 (false).

if {[project_exists $project_name]} {
    puts "\n[INFO] Opening existing project: $project_name"
    project_open $project_name
} else {
    puts "\n[INFO] Creating new project: $project_name"
    project_new $project_name
}

# ------------------------------------------------------------------------------
# STEP 3: Set global project assignments
# ------------------------------------------------------------------------------
# "set_global_assignment" is Quartus Tcl for "set a project property."
# These are the same things you set in: Assignments -> Device/Settings in GUI.

# Target device
set_global_assignment -name FAMILY         "Cyclone IV E"
set_global_assignment -name DEVICE         $device_part

# Top-level module (must match the Verilog module name exactly)
set_global_assignment -name TOP_LEVEL_ENTITY $top_entity

# Add Verilog source file
set_global_assignment -name VERILOG_FILE   $src_file

# Timing constraint file (SDC format -- we created this separately)
set_global_assignment -name SDC_FILE       $sdc_file

# Compiler settings -- map to Assignments -> Settings -> Compiler Settings
set_global_assignment -name OPTIMIZATION_MODE "Balanced"
set_global_assignment -name STRATIX_DEVICE_IO_STANDARD "3.3-V LVCMOS"

puts "[INFO] Project assignments configured."

# ------------------------------------------------------------------------------
# STEP 4: Pin Assignments -- DE2-115 Cyclone IV pins
# ------------------------------------------------------------------------------
# These are the physical pin numbers on the Cyclone IV chip on the DE2-115.
# WRONG pin numbers = your circuit does nothing on hardware.
# These come directly from the DE2-115 User Manual (check your board's silkscreen).
#
# Format: set_location_assignment PIN_<number> -to <signal_name>
# Signal name MUST match the port name in your Verilog module port list.

puts "\n[INFO] Applying DE2-115 pin assignments..."

# Clock
set_location_assignment PIN_Y2   -to CLOCK_50

# Reset button (KEY[0], active-low)
set_location_assignment PIN_M23  -to KEY0

# UART (via MAX3232 RS-232 transceiver chip on DE2-115)
set_location_assignment PIN_G12  -to UART_RXD
set_location_assignment PIN_G9   -to UART_TXD

# Fault injection switches (SW[0] and SW[1])
set_location_assignment PIN_AB28 -to SW0
set_location_assignment PIN_AC28 -to SW1

# Status LEDs (LEDR[0..3])
set_location_assignment PIN_G19  -to LEDR0
set_location_assignment PIN_F19  -to LEDR1
set_location_assignment PIN_E19  -to LEDR2
set_location_assignment PIN_F21  -to LEDR3

puts "[INFO] Pin assignments done."

# ------------------------------------------------------------------------------
# STEP 5: Run the full compilation flow
# ------------------------------------------------------------------------------
# "execute_flow -compile" triggers ALL four stages in sequence:
#   1. Analysis & Synthesis
#   2. Fitter (Place & Route)
#   3. Assembler (generates .sof bitstream)
#   4. TimeQuest Timing Analysis
#
# This is exactly what "Start Compilation" in the GUI does.
# It may take 2-5 minutes for a small design.

puts "\n[INFO] Starting full compilation flow..."
puts "       This takes ~2-5 minutes. Do not close the terminal.\n"

# "catch" wraps the command so if it fails, we handle the error gracefully
# instead of the script dying silently.
set compile_status [catch {execute_flow -compile} compile_error]

if {$compile_status != 0} {
    puts "\n[ERROR] Compilation FAILED."
    puts "        Error message: $compile_error"
    puts "        Check output_files/*.rpt for error details."
    # Write failure to our summary log
    set fh [open "$log_dir/run_summary_${timestamp}.txt" w]
    puts $fh "TIMESTAMP: $timestamp"
    puts $fh "STATUS: COMPILE_FAILED"
    puts $fh "ERROR: $compile_error"
    close $fh
    project_close
    exit 1
}

puts "[INFO] Compilation completed successfully."

# ------------------------------------------------------------------------------
# STEP 6: Extract Timing Results -- the most important output
# ------------------------------------------------------------------------------
# After compilation, TimeQuest has calculated "slack" for every timing path.
# Slack = (time available) minus (time the signal actually takes).
#   Positive slack = PASS -- signal arrives with time to spare
#   Negative slack = FAIL -- signal arrives too late, circuit will glitch
#
# We read the timing report and pull out the worst-case (minimum) slack.
# That single number tells us if the design meets its timing constraints.

puts "\n[INFO] Reading timing analysis results..."

# Load the TimeQuest timing analysis report
# report_timing_summary outputs to the Tcl console -- we capture it to a file
set timing_rpt_path "$out_dir/${project_name}.sta.rpt"

# Try to extract the worst-case setup slack from the report file
# We parse the text file using Tcl's file/string operations
set worst_slack "N/A"
set timing_status "UNKNOWN"

if {[file exists $timing_rpt_path]} {
    set fh [open $timing_rpt_path r]
    set content [read $fh]
    close $fh
    
    # Search for slack value using a regex-style pattern
    # In TimeQuest .sta.rpt, the worst slack appears after "Slack:"
    # We iterate line by line looking for the critical number
    foreach line [split $content "\n"] {
        # Look for a line that contains setup slack information
        if {[regexp {Worst-case setup slack\s*=\s*([-0-9.]+)} $line match slack_val]} {
            set worst_slack $slack_val
            break
        }
        # Alternative pattern in some Quartus 13 report formats
        if {[regexp {slack\s*=\s*([-0-9.]+)} $line match slack_val]} {
            set worst_slack $slack_val
        }
    }
    
    # Determine pass/fail based on slack sign
    if {$worst_slack ne "N/A"} {
        if {$worst_slack >= 0} {
            set timing_status "PASS"
        } else {
            set timing_status "FAIL"
        }
    }
} else {
    puts "[WARNING] Timing report not found at: $timing_rpt_path"
    puts "          Run may have generated it elsewhere -- check output_files/"
}

# ------------------------------------------------------------------------------
# STEP 7: Extract Resource Utilization
# ------------------------------------------------------------------------------
# The fitter report tells us how many logic elements (LEs) were used
# out of the total available on the chip.
# EP4CE115F29C7 has 114,480 LEs total -- a small UART uses very few.

set lut_count  "N/A"
set reg_count  "N/A"
set fit_rpt_path "$out_dir/${project_name}.fit.rpt"

if {[file exists $fit_rpt_path]} {
    set fh [open $fit_rpt_path r]
    while {[gets $fh line] >= 0} {
        # Look for "Total logic elements" line
        if {[regexp {Total logic elements\s*;\s*([0-9,]+)} $line match count]} {
            set lut_count [string map {"," ""} $count]  ;# remove commas from numbers
        }
        # Look for register count
        if {[regexp {Total registers\s*;\s*([0-9,]+)} $line match count]} {
            set reg_count [string map {"," ""} $count]
        }
    }
    close $fh
}

# ------------------------------------------------------------------------------
# STEP 8: Write our own human-readable summary file
# ------------------------------------------------------------------------------
# This is the file that Python's parse_reports.py will read.
# We write key-value pairs so Python can parse them easily.

set summary_file "$log_dir/run_summary_${timestamp}.txt"
set fh [open $summary_file w]

puts $fh "# Quartus Run Summary"
puts $fh "# Generated by run_flow.tcl on $timestamp"
puts $fh ""
puts $fh "TIMESTAMP=$timestamp"
puts $fh "PROJECT=$project_name"
puts $fh "DEVICE=$device_part"
puts $fh "TOP_ENTITY=$top_entity"
puts $fh "COMPILE_STATUS=PASS"
puts $fh "TIMING_STATUS=$timing_status"
puts $fh "WORST_SLACK_NS=$worst_slack"
puts $fh "LUT_COUNT=$lut_count"
puts $fh "REGISTER_COUNT=$reg_count"

close $fh

# Also print to terminal so you can see it live
puts "\n================================================================"
puts " COMPILATION SUMMARY"
puts "================================================================"
puts "  Timestamp       : $timestamp"
puts "  Compile Status  : PASS"
puts "  Timing Status   : $timing_status"
puts "  Worst Slack(ns) : $worst_slack"
puts "  LUT Count       : $lut_count"
puts "  Registers Used  : $reg_count"
puts "================================================================"
puts " Summary written to: $summary_file"
puts "================================================================\n"

# ------------------------------------------------------------------------------
# STEP 9: Close project cleanly
# ------------------------------------------------------------------------------
project_close

puts "[INFO] Tcl flow complete. Quartus project closed cleanly."
puts "       Next step: run Python parse_reports.py to convert to JSON."
