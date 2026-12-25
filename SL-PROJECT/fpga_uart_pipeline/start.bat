@echo off
setlocal enabledelayedexpansion

REM ==============================================================================
REM FILE        : start.bat
REM PROJECT     : FPGA UART Verification Pipeline
REM PURPOSE     : Universal 1-Command Setup, Hardware Detection, and Select-and-Run Menu
REM COMPATIBLE  : ANY Windows PC (Zero manual config required)
REM ==============================================================================

title FPGA UART Pipeline - Universal Runner

REM Resolve project directory
if exist "%~dp0fpga_uart_pipeline" (
    cd /d "%~dp0fpga_uart_pipeline"
) else (
    cd /d "%~dp0"
)

if not exist "python\uart_live_test.py" (
    echo [ERROR] Cannot find fpga_uart_pipeline directory.
    echo Current folder: %CD%
    pause
    exit /b 1
)

if not exist "logs" mkdir "logs"
if not exist "runs" mkdir "runs"

REM Parse CLI flags
set "ARG_MODE="
if /i "%~1"=="--auto" set "ARG_MODE=AUTO"
if /i "%~1"=="--all"  set "ARG_MODE=AUTO"
if /i "%~1"=="--ui"   set "ARG_MODE=2"
if /i "%~1"=="--live" set "ARG_MODE=3"
if /i "%~1"=="--demo" set "ARG_MODE=4"
if /i "%~1"=="--download" set "ARG_MODE=10"

cls
echo ================================================================================
echo   FPGA UART VERIFICATION PIPELINE -- UNIVERSAL 1-COMMAND RUNNER
echo   Project Location: %CD%
echo ================================================================================
echo.

REM ------------------------------------------------------------------------------
REM [1/4] Python Environment & Dependencies
REM ------------------------------------------------------------------------------
echo [1/4] Detecting Python environment...

set "PY_CMD="
python -c "import sys; sys.exit(0)" >nul 2>nul
if %ERRORLEVEL% EQU 0 set "PY_CMD=python"
if not defined PY_CMD (
    py -c "import sys; sys.exit(0)" >nul 2>nul
    if %ERRORLEVEL% EQU 0 set "PY_CMD=py"
)
if not defined PY_CMD (
    python3 -c "import sys; sys.exit(0)" >nul 2>nul
    if %ERRORLEVEL% EQU 0 set "PY_CMD=python3"
)

if not defined PY_CMD (
    echo [!] Python was not detected on this system.
    echo Attempting automatic installation via winget...
    where winget >nul 2>nul
    if %ERRORLEVEL% EQU 0 (
        winget install Python.Python.3.13 --silent --accept-package-agreements --accept-source-agreements
        echo [INFO] Python installed. Please re-run start.bat.
        pause
        exit /b 1
    ) else (
        echo [ERROR] Please install Python from https://www.python.org/downloads/
        pause
        exit /b 1
    )
)

for /f "usebackq delims=" %%V in (`!PY_CMD! --version 2^>^&1`) do set "PY_VER=%%V"
echo   - Python: OK (!PY_VER!)

!PY_CMD! -c "import serial" >nul 2>nul
if %ERRORLEVEL% NEQ 0 (
    echo   - Installing pyserial dependency...
    !PY_CMD! -m pip install pyserial --quiet
    if %ERRORLEVEL% EQU 0 (
        echo   - pyserial: Installed OK
    ) else (
        echo   [WARNING] Failed installing pyserial. Live serial testing may be unavailable.
    )
) else (
    echo   - pyserial: OK
)

REM ------------------------------------------------------------------------------
REM [2/4] Perl Environment Detection
REM ------------------------------------------------------------------------------
echo.
echo [2/4] Detecting Perl environment...

set "PERL_OK=0"
call perl --version >nul 2>nul
if %ERRORLEVEL% EQU 0 (
    set "PERL_OK=1"
    echo   - Perl: Found in system PATH
    goto HARDWARE_SCAN
)

if exist "C:\Program Files\Git\usr\bin\perl.exe" (
    set "PATH=C:\Program Files\Git\usr\bin;!PATH!"
    set "PERL_OK=1"
    echo   - Perl: Found Git Perl (C:\Program Files\Git\usr\bin)
    goto HARDWARE_SCAN
)

if exist "C:\Strawberry\perl\bin\perl.exe" (
    set "PATH=C:\Strawberry\perl\bin;!PATH!"
    set "PERL_OK=1"
    echo   - Perl: Found Strawberry Perl (C:\Strawberry\perl\bin)
    goto HARDWARE_SCAN
)

echo   [!] Perl not found. Attempting background install via winget...
where winget >nul 2>nul
if %ERRORLEVEL% EQU 0 (
    winget install StrawberryPerl.StrawberryPerl --silent --accept-package-agreements --accept-source-agreements >nul 2>nul
)

REM ------------------------------------------------------------------------------
REM [3/4] Hardware & Serial Port Detection
REM ------------------------------------------------------------------------------
:HARDWARE_SCAN
echo.
echo [3/4] Scanning connected FPGA / Serial hardware...

set "DETECTED_PORT="
set "DETECTED_DESC="

for /f "usebackq tokens=1,* delims=|" %%A in (`!PY_CMD! -c "import serial.tools.list_ports; ports=list(serial.tools.list_ports.comports()); print(f'{ports[0].device}|{ports[0].description}' if ports else 'NONE|NONE')" 2^>nul`) do (
    set "DETECTED_PORT=%%A"
    set "DETECTED_DESC=%%B"
)

if "%DETECTED_PORT%"=="NONE" (
    set "DETECTED_PORT="
    set "DETECTED_DESC="
)

if defined DETECTED_PORT (
    echo   [!] HARDWARE DETECTED: %DETECTED_PORT% - %DETECTED_DESC%
) else (
    echo   - No serial hardware detected on COM ports.
    echo     (Simulation mode ready; connect Altera DE2-115 RS-232 cable for live testing)
)

REM ------------------------------------------------------------------------------
REM [4/4] Quartus II Toolchain Check
REM ------------------------------------------------------------------------------
echo.
echo [4/4] Checking Quartus II EDA toolchain...

where quartus_sh >nul 2>nul
if %ERRORLEVEL% EQU 0 (
    echo   - Quartus II: OK (Found in PATH)
    goto HANDLE_ARG
)

if exist "C:\altera\13.0sp1\quartus\bin\quartus_sh.exe" (
    set "PATH=C:\altera\13.0sp1\quartus\bin;!PATH!"
    echo   - Quartus II: OK (C:\altera\13.0sp1)
    goto HANDLE_ARG
)

if exist "C:\altera\13.0\quartus\bin\quartus_sh.exe" (
    set "PATH=C:\altera\13.0\quartus\bin;!PATH!"
    echo   - Quartus II: OK (C:\altera\13.0)
    goto HANDLE_ARG
)

echo   - Quartus II: Not detected (Pipeline runs in simulation/verification mode)

REM ------------------------------------------------------------------------------
REM Action Dispatcher
REM ------------------------------------------------------------------------------
:HANDLE_ARG
if "%ARG_MODE%"=="AUTO" goto DO_AUTO
if defined ARG_MODE (
    set "USER_CHOICE=!ARG_MODE!"
    goto EXEC_CHOICE
)

:MENU
echo.
echo ================================================================================
echo   FPGA UART VERIFICATION PIPELINE -- SELECT ^& RUN MENU
if defined DETECTED_PORT (
    echo   Current Hardware Status: [CONNECTED: !DETECTED_PORT! - !DETECTED_DESC!]
) else (
    echo   Current Hardware Status: [NO HARDWARE DETECTED - Simulation Ready]
)
echo ================================================================================
echo.
echo   [1] AUTO-DETECT HARDWARE ^& RUN PIPELINE (1-Click Run)
echo       - Auto-detects FPGA: runs live test if connected, demo if not
echo       - Parses reports, runs Perl regression aggregator, opens Web UI
echo.
echo   [2] LAUNCH WEB CONTROL PANEL (Paper UI: http://127.0.0.1:8888)
echo       - Interactive visual dashboard with DE2-115 LED rack and logs
echo.
if defined DETECTED_PORT (
echo   [3] RUN LIVE HARDWARE TEST (Connected on %DETECTED_PORT%)
) else (
echo   [3] RUN LIVE HARDWARE TEST (Enter COM port manually)
)
echo   [4] RUN FAST DEMO SIMULATION (No hardware required)
echo   [5] TRANSMIT CUSTOM DATA FORMAT (ASCII / HEX / Binary / Pattern / Burst)
echo   [6] RESCAN CONNECTED HARDWARE (Scan COM Ports)
echo   [7] RUN QUARTUS II SYNTHESIS ^& STA FLOW (Tcl Flow)
echo   [8] VIEW MASTER REGRESSION REPORT (CLI Table)
echo   [9] RESET / CLEAR ALL TEST LOGS ^& DATABASE (Return to clean 0 state)
echo   [10] DIRECT DOWNLOAD QUARTUS II 13.0sp1 (Cyclone IV Web Edition)
echo   [11] EXIT
echo.
echo ================================================================================
set "USER_CHOICE="
set /p USER_CHOICE="Enter choice (1-11) [Default is 1]: "
if "!USER_CHOICE!"=="" set "USER_CHOICE=1"

:EXEC_CHOICE
if "!USER_CHOICE!"=="1" goto DO_AUTO
if "!USER_CHOICE!"=="2" goto DO_UI
if "!USER_CHOICE!"=="3" goto DO_LIVE
if "!USER_CHOICE!"=="4" goto DO_DEMO
if "!USER_CHOICE!"=="5" goto DO_CUSTOM
if "!USER_CHOICE!"=="6" goto DO_RESCAN
if "!USER_CHOICE!"=="7" goto DO_QUARTUS
if "!USER_CHOICE!"=="8" goto DO_REPORT
if "!USER_CHOICE!"=="9" goto DO_CLEAR
if "!USER_CHOICE!"=="10" goto DO_DOWNLOAD
if "!USER_CHOICE!"=="11" goto DO_EXIT

echo [!] Invalid choice, try again.
goto MENU

REM ------------------------------------------------------------------------------
REM Actions
REM ------------------------------------------------------------------------------

:DO_AUTO
echo.
echo ================================================================================
echo   EXECUTING AUTOMATED PIPELINE (Hardware Auto-Detect)
echo ================================================================================
if defined DETECTED_PORT (
    echo [RUN] Hardware detected on %DETECTED_PORT%. Executing live hardware test...
    !PY_CMD! python\uart_live_test.py --port !DETECTED_PORT! --baud 9600 --format ascii --payload "HELLO_FPGA"
) else (
    echo [RUN] No hardware detected. Executing demo simulation test...
    !PY_CMD! python\uart_live_test.py --demo --format ascii --payload "HELLO_FPGA"
)

echo.
echo [RUN] Parsing reports...
if defined DETECTED_PORT (
    !PY_CMD! python\parse_reports.py
) else (
    !PY_CMD! python\parse_reports.py --demo
)

echo.
echo [RUN] Running Perl regression aggregator...
call perl perl\aggregate_report.pl --log-dir logs --output logs\master_report.txt

echo.
echo [DONE] Pipeline run complete! Launching Paper UI Control Panel...
!PY_CMD! python\dashboard_server.py
if "%ARG_MODE%"=="AUTO" exit /b 0
goto MENU

:DO_UI
echo.
echo Launching Web Control Panel Dashboard...
!PY_CMD! python\dashboard_server.py
goto MENU

:DO_DEMO
echo.
echo Running Demo Simulation...
!PY_CMD! python\uart_live_test.py --demo --format ascii --payload "HELLO_FPGA"
!PY_CMD! python\parse_reports.py --demo
call perl perl\aggregate_report.pl --log-dir logs --output logs\master_report.txt
echo.
echo [DONE] Demo simulation completed.
pause
goto MENU

:DO_LIVE
set "TARGET_PORT=%DETECTED_PORT%"
if not defined TARGET_PORT (
    set /p TARGET_PORT="Enter COM port (e.g. COM3, COM4): "
) else (
    echo Using detected hardware port: !TARGET_PORT!
)
if not defined TARGET_PORT set TARGET_PORT=COM3

echo.
echo Running live hardware test on !TARGET_PORT!...
!PY_CMD! python\uart_live_test.py --port !TARGET_PORT! --baud 9600 --format ascii --payload "HELLO_FPGA"
!PY_CMD! python\parse_reports.py
call perl perl\aggregate_report.pl --log-dir logs --output logs\master_report.txt
echo.
pause
goto MENU

:DO_CUSTOM
echo.
echo ================================================================================
echo   TRANSMIT CUSTOM DATA FORMAT (ASCII / HEX / BINARY / PATTERN / BURST)
echo ================================================================================
echo Choose data format:
echo   [1] ASCII Text (e.g. HELLO_FPGA)
echo   [2] Raw HEX Bytes (e.g. 0x55 0xAA 0x12 0xFF)
echo   [3] 8-bit Binary (e.g. 01010101 10101010 11110000)
echo   [4] Digital Pattern (alternating, walking1s, walking0s, count)
echo   [5] Burst Stress Overrun (triggers FIFO overflow)
echo.
set "FMT_CHOICE="
set /p FMT_CHOICE="Select format (1-5) [Default is 1]: "
if "!FMT_CHOICE!"=="" set "FMT_CHOICE=1"

set "FMT_ARG=ascii"
if "!FMT_CHOICE!"=="2" set "FMT_ARG=hex"
if "!FMT_CHOICE!"=="3" set "FMT_ARG=binary"
if "!FMT_CHOICE!"=="4" set "FMT_ARG=pattern"
if "!FMT_CHOICE!"=="5" set "FMT_ARG=burst"

echo.
set "CUSTOM_PAYLOAD="
if "!FMT_ARG!"=="ascii"   set /p CUSTOM_PAYLOAD="Enter ASCII text [Default: HELLO_FPGA]: "
if "!FMT_ARG!"=="hex"     set /p CUSTOM_PAYLOAD="Enter HEX bytes [Default: 0x55 0xAA 0x12 0xFF]: "
if "!FMT_ARG!"=="binary"  set /p CUSTOM_PAYLOAD="Enter Binary bits [Default: 01010101 10101010]: "
if "!FMT_ARG!"=="pattern" set /p CUSTOM_PAYLOAD="Enter pattern preset (alternating/walking1s/walking0s) [Default: alternating]: "
if "!FMT_ARG!"=="burst"   set /p CUSTOM_PAYLOAD="Enter flood byte [Default: 0x42]: "

echo.
if defined DETECTED_PORT (
    echo Running custom test on live hardware port !DETECTED_PORT!...
    !PY_CMD! python\uart_live_test.py --port !DETECTED_PORT! --baud 9600 --format !FMT_ARG! --payload "!CUSTOM_PAYLOAD!"
    !PY_CMD! python\parse_reports.py
) else (
    echo Running custom test in simulation mode...
    !PY_CMD! python\uart_live_test.py --demo --format !FMT_ARG! --payload "!CUSTOM_PAYLOAD!"
    !PY_CMD! python\parse_reports.py --demo
)
call perl perl\aggregate_report.pl --log-dir logs --output logs\master_report.txt
echo.
pause
goto MENU

:DO_RESCAN
echo.
echo Rescanning hardware ports...
!PY_CMD! -c "import serial.tools.list_ports; ports=list(serial.tools.list_ports.comports()); print('\n'.join([f'  * {p.device}: {p.description}' for p in ports]) if ports else '  * No ports found.')"
for /f "usebackq tokens=1,* delims=|" %%A in (`!PY_CMD! -c "import serial.tools.list_ports; ports=list(serial.tools.list_ports.comports()); print(f'{ports[0].device}|{ports[0].description}' if ports else 'NONE|NONE')" 2^>nul`) do (
    set "DETECTED_PORT=%%A"
    set "DETECTED_DESC=%%B"
)
if "%DETECTED_PORT%"=="NONE" (
    set "DETECTED_PORT="
    set "DETECTED_DESC="
)
echo.
pause
goto MENU

:DO_QUARTUS
echo.
echo Running Quartus II synthesis flow...
where quartus_sh >nul 2>nul
if %ERRORLEVEL% NEQ 0 (
    echo [!] Quartus II (quartus_sh) was not found in PATH or standard installation folders.
    echo     Please use Option 10 to download Quartus II 13.0sp1 or install it first.
    pause
    goto MENU
)
quartus_sh -t tcl\run_flow.tcl
!PY_CMD! python\parse_reports.py
call perl perl\aggregate_report.pl --log-dir logs --output logs\master_report.txt
echo.
pause
goto MENU

:DO_REPORT
cls
echo ================================================================================
echo   MASTER REGRESSION REPORT
echo ================================================================================
echo.
if exist "logs\master_report.txt" (
    type "logs\master_report.txt"
) else (
    echo [INFO] No report found yet. Run Option 1 or Option 4 first to generate one.
)
echo.
pause
goto MENU

:DO_CLEAR
echo.
echo Clearing all logs and resetting regression database...
!PY_CMD! -c "import os, glob; [os.remove(f) for ext in ('*.log','*.json','*.csv','*.txt') for f in glob.glob('logs/' + ext)]; print('All test logs and reports cleared.')"
echo [OK] Database reset to clean state.
pause
goto MENU

:DO_DOWNLOAD
call "%~dp0download_quartus.bat"
goto MENU

:DO_EXIT
echo Exiting FPGA UART Verification Pipeline.
exit /b 0
