#!/usr/bin/env python3
"""
================================================================================
FILE        : dashboard_server.py
PROJECT     : FPGA UART Verification Pipeline
PURPOSE     : Local Web Control Panel & REST API server
================================================================================
"""

import http.server
import socketserver
import os
import sys
import json
import subprocess
import webbrowser
import glob
import urllib.parse
from datetime import datetime

# Resolve directories
_THIS_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT = os.path.dirname(_THIS_DIR)
UI_DIR = os.path.join(PROJECT_ROOT, "ui")
LOGS_DIR = os.path.join(PROJECT_ROOT, "logs")

# Hardware & COM port detection
def get_hardware_status():
    """Scan and return real physical serial devices connected to the PC."""
    try:
        import serial.tools.list_ports
        raw_ports = list(serial.tools.list_ports.comports())
        ports = []
        for p in raw_ports:
            ports.append({
                "port": p.device,
                "description": p.description or p.device,
                "hwid": getattr(p, "hwid", "") or ""
            })
        return {
            "detected": len(ports) > 0,
            "count": len(ports),
            "ports": ports
        }
    except Exception as e:
        return {
            "detected": False,
            "count": 0,
            "ports": [],
            "error": str(e)
        }

def get_com_ports():
    hw = get_hardware_status()
    return [p["port"] for p in hw["ports"]]

def get_toolchain_status():
    status = {"python": True, "perl": False, "quartus": False}
    # Check Perl
    try:
        res = subprocess.run(["perl", "--version"], shell=(sys.platform == "win32"), capture_output=True, text=True, timeout=3)
        if res.returncode == 0:
            status["perl"] = True
    except Exception:
        pass
    
    # Check Quartus
    try:
        res = subprocess.run(["quartus_sh", "-v"], capture_output=True, text=True, timeout=3)
        if res.returncode == 0:
            status["quartus"] = True
    except Exception:
        pass
    
    status["hardware"] = get_hardware_status()
    status["ports"] = [p["port"] for p in status["hardware"]["ports"]]
    return status

def parse_regression_data():
    """Parse master regression CSV or return clean empty state if no runs exist."""
    data = {
        "runs": [],
        "latest_slack": None,
        "fmax": None,
        "lut_count": None,
        "pass_rate": None,
        "total_runs": 0,
        "total_faults": 0
    }
    
    csv_files = sorted(glob.glob(os.path.join(LOGS_DIR, "master_report*.csv")))
    target_csv = csv_files[-1] if csv_files else os.path.join(LOGS_DIR, "master_report.csv")
    
    if os.path.exists(target_csv):
        try:
            with open(target_csv, "r", encoding="utf-8", errors="ignore") as f:
                lines = f.readlines()
            
            run_list = []
            total_faults = 0
            pass_count = 0
            
            for line in lines[1:]:
                parts = line.strip().split(",")
                if len(parts) >= 9:
                    run_num, ts, slack, fmax, timing_stat, luts, le_util, uart_stat, faults = parts[:9]
                    try:
                        fault_val = int(faults)
                    except ValueError:
                        fault_val = 0
                    total_faults += fault_val
                    
                    is_pass = (timing_stat.upper() == "PASS" and uart_stat.upper() != "FAIL")
                    if is_pass:
                        pass_count += 1
                        
                    run_list.append({
                        "run_num": run_num,
                        "timestamp": ts,
                        "slack": slack,
                        "fmax": fmax or "50 MHz",
                        "timing_status": timing_stat,
                        "lut_count": luts,
                        "uart_status": uart_stat,
                        "faults": fault_val
                    })
            
            if run_list:
                data["runs"] = run_list
                data["total_runs"] = len(run_list)
                data["total_faults"] = total_faults
                data["pass_rate"] = f"{(pass_count / len(run_list)) * 100:.1f}%"
                last_run = run_list[-1]
                data["fmax"] = last_run.get("fmax", "50 MHz")
                data["lut_count"] = last_run.get("lut_count", "342")
                try:
                    data["latest_slack"] = float(last_run["slack"])
                except ValueError:
                    data["latest_slack"] = last_run["slack"]
        except Exception as e:
            print(f"[ERROR] Failed parsing CSV: {e}")
            
    return data

class DashboardHandler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=UI_DIR, **kwargs)

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        
        if path == "/api/status":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            self.wfile.write(json.dumps(get_toolchain_status()).encode("utf-8"))
            return
            
        elif path == "/api/hardware":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            self.wfile.write(json.dumps(get_hardware_status()).encode("utf-8"))
            return

        elif path == "/api/ports":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            self.wfile.write(json.dumps(get_com_ports()).encode("utf-8"))
            return
            
        elif path == "/api/reports":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            self.wfile.write(json.dumps(parse_regression_data()).encode("utf-8"))
            return

        elif path == "/api/clear-logs":
            cleared = 0
            for ext in ("*.log", "*.json", "*.csv", "*.txt"):
                for f in glob.glob(os.path.join(LOGS_DIR, ext)):
                    try:
                        os.remove(f)
                        cleared += 1
                    except OSError:
                        pass
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"success": True, "cleared_files": cleared}).encode("utf-8"))
            return
            
        elif path == "/api/export-csv":
            csv_path = os.path.join(LOGS_DIR, "master_report.csv")
            if not os.path.exists(csv_path):
                csv_files = sorted(glob.glob(os.path.join(LOGS_DIR, "master_report*.csv")))
                csv_path = csv_files[-1] if csv_files else None
                
            if csv_path and os.path.exists(csv_path):
                self.send_response(200)
                self.send_header("Content-Type", "text/csv")
                self.send_header("Content-Disposition", 'attachment; filename="master_regression_report.csv"')
                self.end_headers()
                with open(csv_path, "rb") as f:
                    self.wfile.write(f.read())
            else:
                self.send_response(404)
                self.end_headers()
            return
            
        super().do_GET()

    def do_POST(self):
        if self.path == "/api/clear-logs":
            cleared = 0
            for ext in ("*.log", "*.json", "*.csv", "*.txt"):
                for f in glob.glob(os.path.join(LOGS_DIR, ext)):
                    try:
                        os.remove(f)
                        cleared += 1
                    except OSError:
                        pass
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"success": True, "cleared_files": cleared}).encode("utf-8"))
            return

        elif self.path == "/api/run-action":
            content_length = int(self.headers.get("Content-Length", 0))
            body = self.rfile.read(content_length).decode("utf-8")
            data = json.loads(body) if body else {}
            
            action = data.get("action", "all")
            mode = data.get("mode", "demo")
            port = data.get("port", "").split()[0] if data.get("port") else ""
            baud = str(data.get("baud", "9600"))
            burst_size = str(data.get("burst_size", "15"))
            data_format = data.get("format", "ascii")
            payload = data.get("payload", "")
            
            output_lines = []
            overall_code = 0
            overrun_detected = False
            framing_detected = False
            
            # Helper to execute command
            def run_cmd(cmd, step_name):
                nonlocal overall_code, overrun_detected, framing_detected
                output_lines.append(f"\n================================================================")
                output_lines.append(f"  {step_name}")
                output_lines.append(f"================================================================")
                output_lines.append(f"Command: {' '.join(cmd)}")
                
                try:
                    res = subprocess.run(
                        cmd,
                        cwd=PROJECT_ROOT,
                        shell=(sys.platform == "win32"),
                        capture_output=True,
                        text=True,
                        timeout=90
                    )
                    out = res.stdout + ("\n" + res.stderr if res.stderr else "")
                    output_lines.append(out.strip())
                    if "OVERRUN_DETECTED" in out:
                        overrun_detected = True
                    if "FRAMING" in out:
                        framing_detected = True
                    if res.returncode != 0:
                        overall_code = res.returncode
                        output_lines.append(f"[!] {step_name} exited with code {res.returncode}")
                    else:
                        output_lines.append(f"[OK] {step_name} completed successfully.")
                except Exception as ex:
                    overall_code = 1
                    output_lines.append(f"[ERROR] Failed to run {step_name}: {ex}")

            # Physical hardware validation for Live mode
            if mode == "live" and action in ("uart", "all"):
                hw = get_hardware_status()
                valid_ports = [p["port"] for p in hw["ports"]]
                if not valid_ports or (port and port not in valid_ports):
                    output_lines.append("\n================================================================")
                    output_lines.append("  [HARDWARE ERROR] NO SERIAL HARDWARE DETECTED")
                    output_lines.append("================================================================")
                    output_lines.append(f"Target Port requested : '{port or 'None selected'}'")
                    output_lines.append(f"Active Ports found    : {valid_ports if valid_ports else 'None'}")
                    output_lines.append("")
                    output_lines.append("Checklist to run Live Hardware Mode:")
                    output_lines.append("  1. Connect your Altera DE2-115 board via RS-232 cable / USB-UART bridge.")
                    output_lines.append("  2. Ensure board power switch is turned ON.")
                    output_lines.append("  3. Check Windows Device Manager under 'Ports (COM & LPT)'.")
                    output_lines.append("  4. Click the 'Scan Hardware' button to detect the newly connected port.")
                    output_lines.append("  5. Or switch to Demo Simulation Mode to test without physical hardware.")
                    
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.end_headers()
                    self.wfile.write(json.dumps({
                        "exit_code": 1,
                        "output": "\n".join(output_lines),
                        "overrun_detected": False,
                        "framing_detected": False
                    }).encode("utf-8"))
                    return
            
            # 1. Action: Quartus Synthesis & STA
            if action in ("quartus", "all") and mode != "demo":
                run_cmd(["quartus_sh", "-t", "tcl/run_flow.tcl"], "Quartus Synthesis & Timing Flow (Tcl)")
            
            # 2. Action: Parse Reports
            if action in ("parse", "all"):
                cmd = [sys.executable, "python/parse_reports.py"]
                if mode == "demo":
                    cmd.append("--demo")
                run_cmd(cmd, "Quartus Report Parser (Python)")
                
            # 3. Action: UART Test
            if action in ("uart", "all"):
                cmd = [sys.executable, "python/uart_live_test.py"]
                if mode == "demo":
                    cmd.append("--demo")
                else:
                    cmd.extend(["--port", port, "--baud", baud])
                
                cmd.extend(["--burst-size", burst_size])
                cmd.extend(["--format", data_format])
                if payload:
                    cmd.extend(["--payload", payload])
                
                title = f"Live UART Hardware Test [{data_format.upper()}] (Python)" if mode != "demo" else f"Demo UART Simulation [{data_format.upper()}] (Python)"
                run_cmd(cmd, title)
                
            # 4. Action: Perl Aggregation
            if action in ("perl", "all"):
                run_cmd(["perl", "perl/aggregate_report.pl", "--log-dir", "logs", "--output", "logs/master_report.txt"], "Master Regression Aggregator (Perl)")
                
            response = {
                "exit_code": overall_code,
                "output": "\n".join(output_lines),
                "overrun_detected": overrun_detected,
                "framing_detected": framing_detected
            }
            
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps(response).encode("utf-8"))
            return

def is_already_running(port=8888):
    try:
        import urllib.request
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/api/status", timeout=1) as resp:
            if resp.status == 200:
                return True
    except Exception:
        pass
    return False

def run_server(port=8888, open_browser=True):
    url = f"http://127.0.0.1:{port}"
    if is_already_running(port):
        print("================================================================")
        print(f" FPGA UART Verification Pipeline Control Panel")
        print(f" Web Server is ALREADY running at: {url}")
        print("================================================================")
        sys.stdout.flush()
        if open_browser:
            webbrowser.open(url)
        return

    socketserver.TCPServer.allow_reuse_address = True
    for p in range(port, port + 20):
        try:
            with socketserver.TCPServer(("127.0.0.1", p), DashboardHandler) as httpd:
                url = f"http://127.0.0.1:{p}"
                print("================================================================")
                print(f" FPGA UART Verification Pipeline Control Panel")
                print(f" Web Server running at: {url}")
                print(f" Press Ctrl+C in terminal to stop")
                print("================================================================")
                sys.stdout.flush()
                if open_browser:
                    webbrowser.open(url)
                httpd.serve_forever()
                break
        except OSError:
            continue

if __name__ == "__main__":
    auto_open = "--no-browser" not in sys.argv
    run_server(port=8888, open_browser=auto_open)
