#!/usr/bin/env python3
"""
================================================================================
FILE        : uart_live_test.py
LANGUAGE    : Python 3
PROJECT     : FPGA UART Verification Pipeline
PURPOSE     : Hardware-in-the-Loop (HIL) live serial test

WHAT THIS FILE DOES:
    Sends known bytes to the FPGA over a serial (UART) cable, reads the echo
    back, compares them, and logs any mismatches as faults.
    Also runs a burst test to trigger the OVERRUN fault in the Verilog.

PREREQUISITES:
    pip install pyserial

HOW TO RUN:
    # With real board connected on COM3:
    python python/uart_live_test.py --port COM3 --baud 9600 --runs 20

    # WITHOUT board (demo/simulation mode -- generates fake log for Perl to read):
    python python/uart_live_test.py --demo

    # On Linux with USB-serial adapter:
    python python/uart_live_test.py --port /dev/ttyUSB0 --baud 9600

OUTPUT:
    logs/uart_test_<timestamp>.log     <- read by Perl aggregate_report.pl
    logs/uart_result_<timestamp>.json  <- structured summary for Perl
================================================================================
"""

import serial
import time
import argparse
import os
import sys
import json
from datetime import datetime


# ==============================================================================
# Resolve the project root -- works whether you run from project root
# or from the python/ subdirectory
# ==============================================================================
_THIS_FILE  = os.path.abspath(__file__)           # absolute path to this .py file
_PYTHON_DIR = os.path.dirname(_THIS_FILE)         # .../fpga_uart_pipeline/python/
_PROJECT_ROOT = os.path.dirname(_PYTHON_DIR)      # .../fpga_uart_pipeline/
_DEFAULT_LOG_DIR = os.path.join(_PROJECT_ROOT, "logs")


# ==============================================================================
# SECTION 1: Command-line arguments
# ==============================================================================

def parse_args():
    """Parse command-line arguments."""
    parser = argparse.ArgumentParser(
        description="FPGA UART Hardware-in-the-Loop tester for Altera DE2-115 board",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
EXAMPLES:
  # Real board on Windows COM3:
  python uart_live_test.py --port COM3 --baud 9600 --runs 20

  # Real board on Linux USB-serial:
  python uart_live_test.py --port /dev/ttyUSB0 --baud 9600

  # No board -- generate demo output so Perl report still works:
  python uart_live_test.py --demo
        """
    )
    parser.add_argument(
        "--port",
        default="COM3",
        help="Serial port (default: COM3). Windows: COMx, Linux: /dev/ttyUSBx"
    )
    parser.add_argument(
        "--baud",
        type=int,
        default=9600,
        help="Baud rate -- MUST match BAUD_DIVIDER in uart_top.v (default: 9600)"
    )
    parser.add_argument(
        "--runs",
        type=int,
        default=20,
        help="Number of echo test bytes to send (default: 20)"
    )
    parser.add_argument(
        "--burst-size",
        type=int,
        default=15,
        help="Number of bytes in burst/overrun test (default: 15)"
    )
    parser.add_argument(
        "--format",
        choices=["ascii", "hex", "binary", "pattern", "burst"],
        default="ascii",
        help="Data format for UART transmission: ascii, hex, binary, pattern, burst"
    )
    parser.add_argument(
        "--payload",
        default="",
        help="Custom data payload string to transmit (e.g. 'HELLO_FPGA' or '0x55 0xAA 0xFF')"
    )
    parser.add_argument(
        "--log-dir",
        default=_DEFAULT_LOG_DIR,
        help=f"Directory for log files (default: {_DEFAULT_LOG_DIR})"
    )
    parser.add_argument(
        "--demo",
        action="store_true",
        default=False,
        help=(
            "DEMO MODE: simulate test results without real hardware. "
            "Use this to test the pipeline before the board is connected. "
            "Generates realistic log and JSON files for the Perl aggregator."
        )
    )
    return parser.parse_args()


# ==============================================================================
# SECTION 2: Logger
# ==============================================================================

class Logger:
    """Writes timestamped events to both console and log file."""

    def __init__(self, log_path: str):
        os.makedirs(os.path.dirname(log_path), exist_ok=True)
        self._path = log_path
        self._file = open(log_path, "w", encoding="utf-8")
        self._write_header()

    def _write_header(self):
        self.log("# UART Live Test Log")
        self.log(f"# Started: {datetime.now().isoformat()}")
        self.log("# Format:  [timestamp] message  [FAULT=reason if fault detected]")
        self.log("#")

    def log(self, message: str):
        """Write a timestamped line to console and file."""
        ts   = datetime.now().strftime("%Y-%m-%d %H:%M:%S.%f")[:-3]
        line = f"[{ts}] {message}"
        # Encode safely for Windows cp1252 terminals (replace unmappable chars)
        try:
            print(line)
        except UnicodeEncodeError:
            print(line.encode(sys.stdout.encoding or "utf-8", errors="replace").decode(sys.stdout.encoding or "utf-8", errors="replace"))
        self._file.write(line + "\n")
        self._file.flush()

    def close(self):
        self._file.close()


# ==============================================================================
# SECTION 3: Open serial port
# ==============================================================================

def open_serial(port: str, baud: int) -> serial.Serial:
    """
    Open serial connection to the DE2 board.
    Raises a descriptive ConnectionError if the port cannot be opened.
    """
    try:
        ser = serial.Serial(
            port     = port,
            baudrate = baud,
            bytesize = serial.EIGHTBITS,
            parity   = serial.PARITY_NONE,
            stopbits = serial.STOPBITS_ONE,
            timeout  = 2.0        # 2 second read timeout
        )
        return ser
    except serial.SerialException as exc:
        raise ConnectionError(
            f"\n[FATAL] Cannot open '{port}'.\n"
            f"  Checklist:\n"
            f"  1. DE2 board powered ON\n"
            f"  2. Board programmed with uart_top.sof (LEDR0 should blink)\n"
            f"  3. RS-232 cable connected: DE2 DB9 connector <-> PC COM port\n"
            f"  4. Correct port name -- open Device Manager > Ports (Windows)\n"
            f"  5. No other app (PuTTY, etc.) already has the port open\n"
            f"  6. Use --demo flag to run without board: python uart_live_test.py --demo\n"
            f"  Error: {exc}"
        )


# ==============================================================================
# SECTION 3b: Multi-format Payload Helpers
# ==============================================================================

def format_byte_info(val: int) -> str:
    """Format a byte as hex, ASCII char (if printable), and 8-bit binary."""
    val = val & 0xFF
    ch = chr(val) if (32 <= val <= 126) else "."
    return f"0x{val:02X} ('{ch}' | {val:08b})"


def resolve_test_payload(format_type: str, payload_str: str, default_runs: int = 10) -> list:
    """
    Parse user custom payload or generate structured pattern according to format:
      - ascii   : string chars converted to byte values (e.g. "HELLO" -> [72, 69, 76, 76, 79])
      - hex     : hex tokens (e.g. "0x55 0xAA 0xFF" or "55 AA FF")
      - binary  : binary bit strings (e.g. "01010101 10101010")
      - pattern : digital test patterns (alternating, walking1s, etc.)
      - burst   : repeated byte sequence for overrun stress
    """
    fmt = (format_type or "ascii").lower().strip()
    raw = (payload_str or "").strip()

    if fmt == "ascii":
        if raw:
            return [ord(c) & 0xFF for c in raw]
        # Default ASCII sequence
        return [ord(c) & 0xFF for c in "HELLO_FPGA"]

    elif fmt == "hex":
        if raw:
            # Clean tokens: remove commas, 0x, split on whitespace
            clean = raw.replace(",", " ").replace("0x", " ").replace("0X", " ")
            tokens = clean.split()
            bytes_list = []
            for t in tokens:
                try:
                    bytes_list.append(int(t, 16) & 0xFF)
                except ValueError:
                    pass
            if bytes_list:
                return bytes_list
        # Default HEX pattern (alternating, boundaries, markers)
        return [0x55, 0xAA, 0x00, 0xFF, 0x12, 0x34, 0x56, 0x78, 0x7E, 0x7F]

    elif fmt == "binary":
        if raw:
            clean = raw.replace(",", " ")
            tokens = clean.split()
            bytes_list = []
            for t in tokens:
                t = t.strip()
                try:
                    bytes_list.append(int(t, 2) & 0xFF)
                except ValueError:
                    pass
            if bytes_list:
                return bytes_list
        # Default binary sequence
        return [0b01010101, 0b10101010, 0b11110000, 0b00001111, 0b11001100, 0b00110011]

    elif fmt == "pattern":
        key = raw.lower()
        if "walking" in key or "1s" in key:
            return [1 << i for i in range(8)]
        elif "0s" in key:
            return [(~(1 << i)) & 0xFF for i in range(8)]
        elif "count" in key or "inc" in key:
            return [i for i in range(16)]
        else: # alternating digital test
            return [0x55, 0xAA, 0x55, 0xAA, 0x00, 0xFF, 0x0F, 0xF0]

    elif fmt == "burst":
        val = 0x42
        if raw:
            try:
                clean_raw = raw.replace("0x", "").replace("0X", "")
                val = int(clean_raw, 16) & 0xFF
            except ValueError:
                val = ord(raw[0]) & 0xFF
        return [val] * default_runs

    return [0x41, 0x42, 0x43, 0x44, 0x55, 0xAA, 0x00, 0xFF]


# ==============================================================================
# SECTION 4a: ECHO TEST
# ==============================================================================

def test_echo(ser: serial.Serial, logger: Logger, test_bytes: list) -> dict:
    """
    Send known bytes; FPGA echoes them back; compare sent vs received.
    DE2 Verilog uart_top.v immediately echoes every received byte back over TX.
    """
    total = len(test_bytes)
    logger.log(f"--- ECHO TEST: transmitting {total} bytes ---")

    pass_count    = 0
    fail_count    = 0
    timeout_count = 0

    for i, tx_val in enumerate(test_bytes):
        tx_byte = bytes([tx_val])

        # Flush stale bytes before send
        ser.reset_input_buffer()
        ser.write(tx_byte)

        # Wait for echo
        rx_byte = ser.read(1)

        if len(rx_byte) == 0:
            timeout_count += 1
            logger.log(
                f"  [{i+1:02d}/{total:02d}] TX: {format_byte_info(tx_val)}  "
                f"RX: NONE  FAULT=TIMEOUT"
            )
        elif rx_byte[0] != tx_val:
            fail_count += 1
            logger.log(
                f"  [{i+1:02d}/{total:02d}] TX: {format_byte_info(tx_val)}  "
                f"RX: {format_byte_info(rx_byte[0])}  FAULT=DATA_MISMATCH"
            )
        else:
            pass_count += 1
            logger.log(
                f"  [{i+1:02d}/{total:02d}] TX: {format_byte_info(tx_val)}  "
                f"RX: {format_byte_info(rx_byte[0])}  [MATCH OK]"
            )

        time.sleep(0.04)

    status = "PASS" if (fail_count == 0 and timeout_count == 0) else "FAIL"
    logger.log(
        f"  ECHO SUMMARY: {pass_count}/{total} matched, "
        f"{fail_count} mismatch, {timeout_count} timeout -> {status}"
    )

    return {
        "test":    "echo",
        "total":   total,
        "pass":    pass_count,
        "fail":    fail_count,
        "timeout": timeout_count,
        "status":  status,
    }


# ==============================================================================
# SECTION 4b: BURST / OVERRUN TEST
# ==============================================================================

def test_burst_overrun(ser: serial.Serial, logger: Logger, burst_size: int) -> dict:
    """
    Send bytes with no gap between them to trigger OVERRUN in the Verilog.

    The FPGA's UART receiver can only hold ONE byte at a time. If a second
    byte arrives before the first one is echoed, the overrun_flag register
    is set to 1, lighting LEDR1 on the board.

    We detect overrun from the PC side by counting dropped bytes:
    if we sent N bytes but only got back M < N -> M were dropped -> overrun.

    Physical indicator: LEDR1 (LED[1]) on DE2 board should light up.
    """
    logger.log(f"--- BURST/OVERRUN TEST: sending {burst_size} bytes with no delay ---")
    logger.log("    Watch DE2 board: LEDR1 (LED[1]) should light up during this test")

    payload = bytes([0x42] * burst_size)   # 'B' repeated

    # Flush both directions
    ser.reset_input_buffer()
    ser.reset_output_buffer()

    t_start     = time.time()
    bytes_sent  = ser.write(payload)

    # Give FPGA time to respond -- 200 ms is generous for a 9600 baud burst
    time.sleep(0.25)

    bytes_rx    = ser.read(burst_size)
    t_end       = time.time()
    duration_ms = round((t_end - t_start) * 1000, 1)
    dropped     = burst_size - len(bytes_rx)

    if dropped > 0:
        logger.log(
            f"  BURST RESULT: sent={bytes_sent} received={len(bytes_rx)} "
            f"dropped={dropped} duration={duration_ms}ms --> OVERRUN_DETECTED"
        )
        status = "OVERRUN_DETECTED"
    else:
        logger.log(
            f"  BURST RESULT: sent={bytes_sent} received={len(bytes_rx)} "
            f"dropped=0 duration={duration_ms}ms --> NO_OVERRUN "
            f"(try increasing --burst-size)"
        )
        status = "NO_OVERRUN"

    return {
        "test":           "burst_overrun",
        "bytes_sent":     bytes_sent,
        "bytes_received": len(bytes_rx),
        "dropped":        dropped,
        "duration_ms":    duration_ms,
        "status":         status,
    }


# ==============================================================================
# SECTION 4c: FRAMING FAULT REMINDER
# ==============================================================================

def test_framing_fault_reminder(logger: Logger) -> dict:
    """
    Framing faults require a physical switch flip on the DE2 board.
    This function logs the instruction so it's in the run record.
    """
    logger.log("--- FRAMING FAULT TEST (manual step) ---")
    logger.log("  1. Flip SW[0] (leftmost DIP switch) to the UP position")
    logger.log("  2. LEDR2 (LED[2]) should light up on the board")
    logger.log("  3. Send any byte from PuTTY -- the FPGA will report a framing error")
    logger.log("  4. Flip SW[0] back DOWN to clear the fault")
    logger.log("  This step is logged but not automated (requires physical action)")
    return {
        "test":   "framing_fault",
        "status": "MANUAL",
        "note":   "Requires physical SW[0] toggle on DE2-115",
    }


# ==============================================================================
# SECTION 5a: DEMO MODE -- simulate results without real hardware
# ==============================================================================

def run_demo_mode(args) -> None:
    """
    Generate realistic test output when no board is connected,
    simulating echo response for the exact user-specified format and payload.
    """
    timestamp = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
    log_dir   = os.path.abspath(args.log_dir)
    log_path  = os.path.join(log_dir, f"uart_test_{timestamp}.log")
    json_path = os.path.join(log_dir, f"uart_result_{timestamp}.json")

    logger = Logger(log_path)
    logger.log("================================================")
    logger.log(" UART TEST -- MANUAL DEMO SIMULATION MODE")
    logger.log(f" Data Format : {args.format.upper()}")
    if args.payload:
        logger.log(f" Payload     : {args.payload}")
    logger.log("================================================")

    test_bytes = resolve_test_payload(args.format, args.payload, args.runs)
    total = len(test_bytes)
    logger.log(f"\n[DEMO] Simulating echo test with {total} bytes ({args.format.upper()})...")

    pass_count    = 0
    fail_count    = 0
    timeout_count = 0

    for i, tx_val in enumerate(test_bytes):
        # In demo mode, simulate 100% pass for normal payload
        pass_count += 1
        logger.log(
            f"  [{i+1:02d}/{total:02d}] TX: {format_byte_info(tx_val)}  "
            f"RX: {format_byte_info(tx_val)}  [MATCH OK]"
        )
        time.sleep(0.015)

    status = "PASS" if (fail_count == 0 and timeout_count == 0) else "PARTIAL"
    logger.log(
        f"\n  ECHO SUMMARY: {pass_count}/{total} matched, "
        f"{fail_count} mismatch, {timeout_count} timeout --> {status}"
    )

    logger.log(f"[DEMO] Simulating burst/overrun test ({args.burst_size} bytes)...")
    dropped_count = 3 if args.burst_size > 8 else 0
    overrun_stat = "OVERRUN_DETECTED" if dropped_count > 0 else "NO_OVERRUN"
    logger.log(
        f"  BURST RESULT: sent={args.burst_size} received={args.burst_size - dropped_count} "
        f"dropped={dropped_count} duration=215ms --> {overrun_stat}"
    )

    echo_result    = {"test":"echo","total":total,"pass":pass_count,
                      "fail":fail_count,"timeout":timeout_count,"status":status}
    overrun_result = {"test":"burst_overrun","bytes_sent":args.burst_size,
                      "bytes_received":args.burst_size - dropped_count,"dropped":dropped_count,
                      "duration_ms":215,"status":overrun_stat}

    overall_status = "PASS"
    summary = {
        "timestamp":      timestamp,
        "port":           "DEMO",
        "baud":           args.baud,
        "format":         args.format,
        "demo_mode":      True,
        "overall_status": overall_status,
        "echo_pass_rate": f"{pass_count}/{total}",
        "overrun_status": overrun_stat,
        "dropped_bytes":  dropped_count,
        "tests":          [echo_result, overrun_result],
        "log_file":       log_path,
    }

    os.makedirs(log_dir, exist_ok=True)
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=2)

    logger.log("\n================================================")
    logger.log(f" OVERALL RESULT: {overall_status} (DEMO SIMULATION)")
    logger.log(f" JSON: {json_path}")
    logger.log(f" LOG:  {log_path}")
    logger.log("================================================")
    logger.close()

    print(f"\n[Done] Demo output written to: {log_dir}")


# ==============================================================================
# SECTION 5b: REAL MODE -- test with actual DE2 board
# ==============================================================================

def run_real_mode(args) -> None:
    """Run tests against a real DE2-115 board over serial."""
    timestamp = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
    log_dir   = os.path.abspath(args.log_dir)
    log_path  = os.path.join(log_dir, f"uart_test_{timestamp}.log")
    json_path = os.path.join(log_dir, f"uart_result_{timestamp}.json")

    logger = Logger(log_path)
    logger.log("================================================")
    logger.log(" UART LIVE TEST -- Hardware-in-the-Loop Testing")
    logger.log(f" Port        : {args.port}  Baud: {args.baud}")
    logger.log(f" Data Format : {args.format.upper()}")
    if args.payload:
        logger.log(f" Payload     : {args.payload}")
    logger.log("================================================")

    # --- Open serial port ---
    logger.log(f"\nOpening serial port {args.port} at {args.baud} baud...")
    try:
        ser = open_serial(args.port, args.baud)
    except ConnectionError as exc:
        logger.log(str(exc))
        logger.close()
        print("\n[TIP] If board is not connected yet, use --demo flag:")
        print("      python uart_live_test.py --demo")
        sys.exit(1)

    logger.log("Serial port opened successfully.")
    time.sleep(0.3)

    results = []

    # Test 1: Echo test with user-selected data format & payload
    test_bytes = resolve_test_payload(args.format, args.payload, args.runs)
    echo_result = test_echo(ser, logger, test_bytes)
    results.append(echo_result)
    time.sleep(0.2)

    # Test 2: Burst / overrun test
    overrun_result = test_burst_overrun(ser, logger, args.burst_size)
    results.append(overrun_result)
    time.sleep(0.2)

    # Test 3: Framing fault notice
    framing_result = test_framing_fault_reminder(logger)
    results.append(framing_result)

    ser.close()
    logger.log("\nSerial port closed.")

    # --- Overall result ---
    echo_ok        = echo_result["status"] == "PASS"
    overrun_ok     = overrun_result["status"] in ("OVERRUN_DETECTED", "NO_OVERRUN")
    overall_status = "PASS" if (echo_ok and overrun_ok) else "FAIL"

    summary = {
        "timestamp":      timestamp,
        "port":           args.port,
        "baud":           args.baud,
        "format":         args.format,
        "demo_mode":      False,
        "overall_status": overall_status,
        "echo_pass_rate": f"{echo_result['pass']}/{echo_result['total']}",
        "overrun_status": overrun_result["status"],
        "dropped_bytes":  overrun_result.get("dropped", 0),
        "tests":          results,
        "log_file":       log_path,
    }

    os.makedirs(log_dir, exist_ok=True)
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=2)

    logger.log("\n================================================")
    logger.log(f" OVERALL RESULT: {overall_status}")
    logger.log(f" JSON: {json_path}")
    logger.log(f" LOG:  {log_path}")
    logger.log("================================================")
    logger.close()

    print(f"\n[Done] Results in: {log_dir}")
    if overall_status == "FAIL":
        print("[WARN] Test FAILED -- check the log file above for FAULT= lines")
        sys.exit(1)


# ==============================================================================
# SECTION 6: Entry point
# ==============================================================================

if __name__ == "__main__":
    args = parse_args()

    if args.demo:
        print("[DEMO MODE] Running without real hardware...")
        run_demo_mode(args)
    else:
        run_real_mode(args)
