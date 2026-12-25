# Timing Constraint File for FPGA UART Verification Pipeline
# Board    : Altera DE2-115 (Cyclone IV EP4CE115F29C7)
# Tool     : Quartus II 13.0 TimeQuest Timing Analyzer
# Format   : SDC (Synopsys Design Constraints) — industry standard format

# ==============================================================================
# WHAT IS AN SDC FILE?
# ==============================================================================
# SDC stands for "Synopsys Design Constraints."
# It tells the timing analysis tool (TimeQuest) what the rules are:
#   - What is your clock frequency?
#   - Which paths need to meet tight timing? Which can be ignored?
#
# Without this file, TimeQuest either refuses to analyze, or makes up
# assumptions that don't match your real board.
#
# The most important constraint: "create_clock" — it tells TimeQuest
# that CLOCK_50 (pin Y2 on the DE2-115) runs at 50 MHz.
# TimeQuest then calculates: "does every signal in this design settle
# within 20 ns (one clock period at 50 MHz)?"  If yes → PASS (positive slack).

# ==============================================================================
# PRIMARY CLOCK CONSTRAINT
# ==============================================================================
# create_clock syntax:
#   create_clock -period <nanoseconds> [get_ports <pin_name>]
#
# 50 MHz = 1/50,000,000 Hz = 20 ns period
# The -name just gives it a human-readable label in reports.

create_clock \
    -name  "clk_50mhz" \
    -period 20.0 \
    [get_ports CLOCK_50]

# ==============================================================================
# INPUT/OUTPUT DELAY CONSTRAINTS
# ==============================================================================
# These tell TimeQuest to account for setup/hold time at the board I/O pins.
#
# For UART:
# - UART_RXD arrives from an external device with some propagation delay.
#   We tell TimeQuest: "assume data arrives up to 3 ns after clock edge."
# - UART_TXD must be stable before the next device's clock edge.
#   We tell TimeQuest: "it must be driven at least 2 ns before clock edge."
#
# These numbers are conservative estimates — real values depend on your
# RS-232 cable length and the external device's timing specs.

set_input_delay  -clock clk_50mhz -max 3.0 [get_ports UART_RXD]
set_input_delay  -clock clk_50mhz -max 3.0 [get_ports {SW0 SW1 KEY0}]
set_output_delay -clock clk_50mhz -max 2.0 [get_ports UART_TXD]
set_output_delay -clock clk_50mhz -max 2.0 [get_ports {LEDR0 LEDR1 LEDR2 LEDR3}]

# ==============================================================================
# FALSE PATH CONSTRAINTS (optional — prevents spurious timing warnings)
# ==============================================================================
# Some paths in the design don't need timing analysis because they are:
# - Reset paths (async, not clocked)
# - Status LEDs (slow human-visible signals, don't care about ns precision)
#
# "set_false_path" tells TimeQuest: "don't check timing for these paths."
# This cleans up the report by removing non-critical warnings.

# The reset (KEY0) is asynchronous — its timing relative to the clock
# doesn't need to be analyzed (our Verilog handles it correctly already).
set_false_path -from [get_ports KEY0] -to [all_registers]

# Heartbeat counter output to LED — it changes at ~1.5 Hz, not timing-critical
set_false_path -from [all_registers] -to [get_ports LEDR0]
