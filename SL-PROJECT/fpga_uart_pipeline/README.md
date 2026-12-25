# FPGA UART Verification Pipeline
### Automated RTL Verification Using Tcl + Python + Perl + Bash
**Board:** Altera DE2-115 · **Chip:** Cyclone IV EP4CE115F29C7 · **Tool:** Quartus II 13.0

---

## What Is This Project? (One Paragraph)

You are building a **small digital circuit** (a UART serial communicator) on your FPGA chip,
and then writing **automation scripts** that compile it, test it on real hardware, and report
the results — all without clicking any GUI buttons. This automated test-and-report loop is
called a **verification regression pipeline**, and running one is a real, distinct job function
in the chip design industry called **Design Verification (DV) Engineering**.

---

## Project File Structure

```
fpga_uart_pipeline/
│
├── rtl/
│   └── uart_top.v            ← Verilog: the actual circuit on the FPGA
│
├── tcl/
│   └── run_flow.tcl          ← Tcl: automates Quartus compile + timing analysis
│
├── python/
│   ├── uart_live_test.py     ← Python: talks to real board over serial cable
│   └── parse_reports.py      ← Python: converts Quartus reports to clean JSON
│
├── perl/
│   └── aggregate_report.pl   ← Perl: builds master summary from all run logs
│
├── bash/
│   └── run_pipeline.sh       ← Bash: ONE command to run everything above
│
├── constraints/
│   └── uart_project.sdc      ← SDC: tells Quartus what clock speed to target
│
├── logs/                     ← Created automatically: all log/JSON/report files
├── output_files/             ← Created automatically: Quartus .rpt and .sof files
└── runs/                     ← Created automatically: per-run archived outputs
```

---

## Which Language Does Exactly What? (Layman's Version)

Think of a factory that makes a gadget and tests it:

| Language | Role in the Factory | What it Talks To |
|---|---|---|
| **Verilog** | The gadget itself — the circuit on the FPGA | Hardware (FPGA chip) |
| **Tcl** | Machine operator — presses Quartus's buttons automatically | Quartus II tool |
| **Python** | Quality inspector — plugs a test wire in and checks the gadget | Real board (serial cable) + Quartus report files |
| **Perl** | Accountant — reads all the test paperwork across all runs and makes one table | Log files from previous runs |
| **Bash** | Manager — tells each person to do their job, in order | All of the above |

**Data flows like this:**

```
[Verilog design]
     │ compiled by
     ▼
[Tcl script] ──► Quartus produces ──► .sof (bitstream) + .rpt (timing reports)
                                           │
                     ┌─────────────────────┘
                     │
              .sof loaded onto DE2-115 board
                     │
              board is now running the UART circuit
                     │ (serial cable)
                     ▼
[Python uart_live_test.py] sends/receives bytes ──► uart_test_*.log + uart_result_*.json
[Python parse_reports.py]  reads .rpt files    ──► parsed_*.json
                     │
                     ▼
[Perl aggregate_report.pl] reads all JSON + logs ──► master_report_*.txt  (THE DEMO TABLE)
                     ▲
                     │  all stages triggered by one command
[Bash run_pipeline.sh]
```

---

## Stage 0: Get Your Toolchain Working First

### Step 0.1 — Verify Your Board's Exact Chip Part Number

Look at the FPGA chip on your DE2-115 board. The silkscreen text on the chip should say:

```
EP4CE115F29C7
```

If it says something different, update the `device_part` variable in `tcl/run_flow.tcl`.

### Step 0.2 — Pin Numbers for DE2-115 (Cyclone IV)

| Signal | FPGA Pin | Notes |
|---|---|---|
| CLOCK_50 | PIN_Y2 | 50 MHz master clock |
| UART_RXD | PIN_G12 | Receive from PC (via MAX3232) |
| UART_TXD | PIN_G9 | Transmit to PC (via MAX3232) |
| KEY[0] (reset) | PIN_M23 | Active-LOW pushbutton |
| SW[0] | PIN_AB28 | Framing fault injection switch |
| SW[1] | PIN_AC28 | Burst mode enable switch |
| LEDR[0] | PIN_G19 | Heartbeat LED |
| LEDR[1] | PIN_F19 | Overrun fault LED |
| LEDR[2] | PIN_E19 | Framing fault LED |
| LEDR[3] | PIN_F21 | RX activity LED |

> **IMPORTANT:** These come from the official DE2-115 manual. One wrong pin = silent failure.
> Always cross-check against your board's user manual Chapter 3 (Pin Table).

### Step 0.3 — The Blink Test (Do This Before UART)

Prove the toolchain works end-to-end with something trivial:

1. Create project in Quartus → device `EP4CE115F29C7`
2. Create `blink_test.v`:

```verilog
module blink_test (
    input  CLOCK_50,
    output LEDR0
);
    reg [25:0] cnt = 0;
    always @(posedge CLOCK_50)
        cnt <= cnt + 1;
    assign LEDR0 = cnt[25];  // blinks ~1.5x/sec
endmodule
```

3. Assign pins: `CLOCK_50 → PIN_Y2`, `LEDR0 → PIN_G19`
4. Compile → Program → LED[0] should blink

**LED blinks** = your entire chain works (Verilog → Quartus → USB-Blaster → board) ✓

---

## Stage 1: Load the UART Design Manually

1. File → New Project Wizard → name `uart_project` → top entity `uart_top`
2. Add file: `rtl/uart_top.v`
3. Device: Cyclone IV E → `EP4CE115F29C7`
4. Processing → Start Compilation (3–5 mins)
5. Tools → Programmer → Add `output_files/uart_project.sof` → Start

**Expected on board:**
- `LEDR0` blinks (heartbeat) — circuit is alive
- All other LEDs OFF — no faults

### Test Manually with PuTTY First

1. Download PuTTY: https://www.putty.org/
2. Serial → COM3 → Speed 9600 → Data 8 → Parity None → Stop 1 → Open
3. Type any character → should echo back immediately
4. Type `A` → get `A` back = UART working ✓

---

## Stage 2: Tcl Automation (Replace Clicking with a Script)

### Add Quartus to PATH

```cmd
set PATH=C:\altera\13.0\quartus\bin;%PATH%
quartus_sh --version
```

Expected: `Quartus II Version 13.0.0 ...`

### Run the Tcl Script

```cmd
cd E:\krishna\fpga_uart_pipeline
quartus_sh -t tcl\run_flow.tcl
```

**Expected terminal output:**
```
================================================================
 Quartus Automated Flow Starting: 2026-10-03_15-00-00
 Device  : EP4CE115F29C7
================================================================
[INFO] Compilation completed successfully.
 Timing Status   : PASS
 Worst Slack(ns) : 8.234
 LUT Count       : 342
================================================================
```

**Files produced in `output_files/`:**
- `uart_project.sof` — load onto board
- `uart_project.sta.rpt` — timing report (Python reads this)
- `uart_project.fit.rpt` — resource usage report (Python reads this)
- `logs/run_summary_<timestamp>.txt` — our own key=value summary

**What is slack?**
> Slack = time available − time the signal actually takes.
> Positive = safe. Negative = your circuit will glitch at that speed.
> 8.234 ns slack at 50 MHz means you have plenty of headroom.

---

## Stage 3: Python Tests

### Install pyserial

```cmd
pip install pyserial
```

### Live UART Test

```cmd
python python\uart_live_test.py --port COM3 --baud 9600 --runs 20
```

**Expected output:**
```
[15:30:02]  Echo[000]: TX=0x41 RX=0x41  OK
[15:30:02]  Echo[001]: TX=0x42 RX=0x42  OK
...
[15:30:03]  Echo Result: 20/20 PASS

[15:30:04]  Burst Result: sent=10 received=7 dropped=3 → OVERRUN_DETECTED
```

> **TIP:** When the burst test runs, watch your DE2 board.
> `LEDR1` should light up — that's the `overrun_flag` register going HIGH inside the FPGA.
> Physical proof your test detected a real hardware condition.

**Output files:**
- `logs/uart_test_<timestamp>.log` — every event with timestamps
- `logs/uart_result_<timestamp>.json` — structured summary for Perl

### Parse Quartus Reports

```cmd
python python\parse_reports.py --log-dir logs --out-files-dir output_files --out-dir logs
```

Reads messy `.rpt` files, writes clean JSON:
```json
{
  "timestamp": "2026-10-03_15-00-00",
  "compile_status": "PASS",
  "timing_status": "PASS",
  "worst_slack_ns": 8.234,
  "lut_count": 342,
  "le_utilization": 0.3
}
```

---

## Stage 4: Perl Aggregator (The Demo Table)

After running the pipeline several times:

```cmd
perl perl\aggregate_report.pl --log-dir logs --output-dir logs
```

**This is your demo — what you show in your interview:**

```
================================================================================
  FPGA UART VERIFICATION PIPELINE — MASTER REGRESSION REPORT
================================================================================

Run#  Timestamp             Slack(ns)  Timing  LUTs   UART_Status  Faults
------+----------------------+-----------+--------+-------+-------------+-------
1     2026-10-03_15-00-00   +8.234     PASS    342    PASS         3
2     2026-10-04_10-30-00   +7.891     PASS    342    PASS         3

STATISTICS:
  Total runs   : 2     Passed: 2     Total faults found: 6     Pass rate: 100.0%
================================================================================
```

---

## Stage 5: One-Command Pipeline (Bash)

```bash
# Git Bash or WSL on Windows
cd /e/krishna/fpga_uart_pipeline
bash bash/run_pipeline.sh --port COM3 --baud 9600
```

**Flags:**
```bash
bash bash/run_pipeline.sh --skip-uart    # skip if board not connected
bash bash/run_pipeline.sh --skip-tcl     # skip if already compiled
bash bash/run_pipeline.sh --port COM5    # different COM port
```

---

## Fault Injection Explained

| Fault | Trigger | LED | Python Detects As |
|---|---|---|---|
| **Overrun** | Python burst test (automatic) | LEDR1 ON | Fewer bytes received than sent |
| **Framing** | Flip SW[0] UP on DE2 board | LEDR2 ON | Missing/corrupted data |

**Why inject faults?** A detector that never sees a real fault proves nothing.
By injecting known faults and confirming detection, you prove the pipeline is real — not silently passing everything.

---

## Troubleshooting

| Symptom | Likely Cause | Fix |
|---|---|---|
| `quartus_sh not found` | Not on PATH | `set PATH=C:\altera\13.0\quartus\bin;%PATH%` |
| Compile fails: device not found | Wrong part number | Check chip silkscreen |
| LED does not blink | Wrong pin | Cross-check DE2-115 manual |
| PuTTY shows nothing | Wrong COM port | Device Manager → Ports |
| Echo test: all timeout | Board not programmed | Run quartus_pgm first |
| Echo test: wrong bytes | Baud mismatch | Check Python `--baud` matches Verilog `BAUD_DIVIDER` |
| Overrun not triggered | Burst too small | Increase `--burst-size` to 50 |

---

## Interview Answer

> "I built an automated FPGA verification pipeline on a Cyclone IV DE2-115 board.
> The Verilog implements a UART controller with intentional fault injection — a hardware
> overrun on burst traffic and a switch-triggered framing error. Tcl scripts automate the
> complete Quartus compilation flow, eliminating manual GUI interaction. Python performs
> hardware-in-the-loop testing over serial: sending patterns, detecting echoes, logging
> faults with timestamps. A Perl aggregator reads all run logs and produces a regression
> trend table across iterations. Bash orchestrates the entire pipeline in one command.
> This is structurally identical to how production embedded CI pipelines work:
> build → flash → test → report."

---

## Quick Reference

### 🚀 Windows 1-Click Runner (No WSL Required):
```cmd
:: From either E:\krishna or E:\krishna\fpga_uart_pipeline:
run.bat                 :: Interactive Menu (1-click options)
run.bat --demo          :: Automated simulation demo (Python + Perl, no board needed)
run.bat --live          :: Live hardware test on COM3
```

### Manual Individual Commands:
```bash
# Tcl: Compile design
quartus_sh -t tcl/run_flow.tcl

# Program board
quartus_pgm -c "USB-Blaster" -m JTAG -o "p;output_files/uart_project.sof"

# Python: Live test
python python/uart_live_test.py --port COM3 --baud 9600 --runs 20

# Python: Parse reports
python python/parse_reports.py --log-dir logs --out-files-dir output_files

# Perl: Aggregate all runs
perl perl/aggregate_report.pl --log-dir logs

# Bash: Run everything (in Git Bash)
bash bash/run_pipeline.sh --port COM3
```

---

## Learning Checkpoints

Before moving to the next stage, answer these:

**After blink test:**
- [ ] What does USB-Blaster do? *(JTAG programmer — downloads bitstream)*
- [ ] What is a `.sof` file? *(SRAM Object File — volatile bitstream, lost on power-off)*

**After UART design:**
- [ ] What is a start bit? Why does UART need it? *(Signals "byte coming" — no shared clock wire)*
- [ ] How did we get baud divider = 5208? *(50,000,000 / 9600 = 5208 clock cycles per bit)*

**After Tcl:**
- [ ] What 4 stages does `execute_flow -compile` run? *(Synthesis, Fitter, Assembler, Timing)*
- [ ] Positive slack = ? Negative slack = ? *(PASS / FAIL)*

**After Python:**
- [ ] Why reset the input buffer before each echo test? *(Clear stale bytes that could corrupt the result)*

**After Perl:**
- [ ] Difference between Python and Perl in this project? *(Python = live hardware; Perl = reads old files)*

---

*Project covers: RTL (Verilog), EDA automation (Tcl), hardware-in-loop testing (Python), log aggregation (Perl), CI pipeline (Bash)*
