@echo off
setlocal enabledelayedexpansion

REM ==============================================================================
REM FILE        : run_pipeline.bat
REM PROJECT     : FPGA UART Verification Pipeline
REM PURPOSE     : 1-Click native Windows runner for Python, Perl, and Quartus
REM WORKS IN    : Windows CMD and PowerShell (No WSL required!)
REM ==============================================================================

title FPGA UART Verification Pipeline Runner

REM Ensure we are inside the fpga_uart_pipeline directory
if exist "%~dp0fpga_uart_pipeline" (
    cd /d "%~dp0fpga_uart_pipeline"
) else (
    cd /d "%~dp0"
)

REM Verify we are in the right folder
if not exist "python\uart_live_test.py" (
    echo [ERROR] Cannot find fpga_uart_pipeline files.
    echo Current folder: %CD%
    echo Please make sure run_pipeline.bat is in E:\krishna or E:\krishna\fpga_uart_pipeline
    pause
    exit /b 1
)

REM Ensure logs directory exists
if not exist "logs" mkdir "logs"
if not exist "runs" mkdir "runs"

REM Check if arguments were passed (e.g. run_pipeline.bat --demo)
if not "%~1"=="" (
    if "%~1"=="--ui" goto RUN_UI
    if "%~1"=="--demo" goto RUN_DEMO
    if "%~1"=="--live" goto RUN_LIVE_ARGS
    if "%~1"=="--download" goto RUN_DOWNLOAD
    if "%~1"=="--help" goto SHOW_HELP
    goto RUN_CUSTOM_ARGS
)

:MENU
cls
echo ================================================================================
echo   FPGA UART VERIFICATION PIPELINE - NATIVE WINDOWS RUNNER
echo   Location: %CD%
echo ================================================================================
echo.
echo   [1] LAUNCH WEB CONTROL PANEL UI (Recommended)
echo       - Interactive Dashboard with Real-Time DE2-115 LED Status
echo       - Timing Slack, Resource Utilization, and Pass Rate Cards
echo       - Toggle Live Hardware Mode vs Simulation Demo Mode with 1-click
echo.
echo   [2] RUN FULL SIMULATION / DEMO (Terminal CLI Mode)
echo       - Generates realistic synthesis timing report (Python)
echo       - Simulates 20-byte live serial test with fault injection (Python)
echo       - Aggregates regression data into master summary table (Perl)
echo.
echo   [3] RUN LIVE HARDWARE TEST (DE2-115 Board Connected)
echo       - Tests real FPGA over RS-232 serial COM port
echo       - Detects loopback response, timeouts, and overrun faults
echo       - Updates Perl regression report
echo.
echo   [4] RUN QUARTUS TCL COMPILATION (Requires Quartus II 13.0)
echo       - Compiles RTL uart_top.v to Cyclone IV bitstream
echo.
echo   [5] VIEW LATEST MASTER REGRESSION REPORT
echo.
echo   [6] DIRECT DOWNLOAD QUARTUS II 13.0sp1 (For Cyclone IV)
echo       - Downloads official installer directly in terminal (no login needed)
echo.
echo   [7] EXIT
echo.
echo ================================================================================
set /p CHOICE="Enter choice (1-7) [Default is 1]: "
if "%CHOICE%"=="" set CHOICE=1
if "%CHOICE%"=="1" goto RUN_UI
if "%CHOICE%"=="2" goto RUN_DEMO
if "%CHOICE%"=="3" goto RUN_LIVE
if "%CHOICE%"=="4" goto RUN_QUARTUS
if "%CHOICE%"=="5" goto VIEW_REPORT
if "%CHOICE%"=="6" goto RUN_DOWNLOAD
if "%CHOICE%"=="7" goto EXIT_SCRIPT

echo [!] Invalid choice, try again.
pause
goto MENU

:RUN_UI
cls
call "%~dp0ui.bat"
goto MENU

:RUN_DOWNLOAD
cls
call "%~dp0download_quartus.bat"
goto MENU

REM ==============================================================================
REM OPTION 1: FULL DEMO PIPELINE (No Board Needed)
REM ==============================================================================
:RUN_DEMO
cls
echo ================================================================================
echo   STAGE 1: Report Parsing Simulation (Python)
echo ================================================================================
python python\parse_reports.py --demo
if %ERRORLEVEL% NEQ 0 (
    echo [!] Warning in parse_reports.py
)

echo.
echo ================================================================================
echo   STAGE 2: Live UART Test Simulation (Python)
echo ================================================================================
python python\uart_live_test.py --demo
if %ERRORLEVEL% NEQ 0 (
    echo [!] Warning in uart_live_test.py
)

echo.
echo ================================================================================
echo   STAGE 3: Master Regression Aggregation (Perl)
echo ================================================================================
perl perl\aggregate_report.pl --log-dir logs --output logs\master_report.txt
if %ERRORLEVEL% NEQ 0 (
    echo [!] Warning in aggregate_report.pl
)

echo.
echo ================================================================================
echo   DEMO PIPELINE COMPLETE!
echo   Report saved to: %CD%\logs\master_report.txt
echo ================================================================================
echo.
pause
goto MENU

REM ==============================================================================
REM OPTION 2: LIVE HARDWARE TEST ON FPGA BOARD
REM ==============================================================================
:RUN_LIVE
cls
echo ================================================================================
echo   LIVE HARDWARE TEST SETUP
echo ================================================================================
echo Before proceeding:
echo   1. Connect DE2-115 board power and turn it ON.
echo   2. Connect RS-232 serial cable (DB9 or USB-serial adapter) to PC.
echo   3. Program uart_top.sof to Cyclone IV (LEDR0 should be blinking).
echo.
set /p LIVE_PORT="Enter COM port (e.g. COM3, COM4) [Default: COM3]: "
if "%LIVE_PORT%"=="" set LIVE_PORT=COM3
set /p LIVE_BAUD="Enter Baud Rate [Default: 9600]: "
if "%LIVE_BAUD%"=="" set LIVE_BAUD=9600

echo.
echo Running Live Hardware Test on %LIVE_PORT% at %LIVE_BAUD% baud...
python python\uart_live_test.py --port %LIVE_PORT% --baud %LIVE_BAUD%
echo.
echo Aggregating results with Perl...
perl perl\aggregate_report.pl --log-dir logs --output logs\master_report.txt
echo.
pause
goto MENU

:RUN_LIVE_ARGS
set LIVE_PORT=%~2
if "%LIVE_PORT%"=="" set LIVE_PORT=COM3
python python\uart_live_test.py --port %LIVE_PORT% --baud 9600
perl perl\aggregate_report.pl --log-dir logs --output logs\master_report.txt
goto EXIT_SCRIPT

REM ==============================================================================
REM OPTION 3: QUARTUS TCL COMPILATION
REM ==============================================================================
:RUN_QUARTUS
cls
echo ================================================================================
echo   QUARTUS II SYNTHESIS & TIMING ANALYSIS (Tcl)
echo ================================================================================
where quartus_sh >nul 2>nul
if %ERRORLEVEL% NEQ 0 (
    if exist "C:\altera\13.0\quartus\bin\quartus_sh.exe" (
        set "PATH=C:\altera\13.0\quartus\bin;!PATH!"
    ) else if exist "C:\altera\13.0sp1\quartus\bin\quartus_sh.exe" (
        set "PATH=C:\altera\13.0sp1\quartus\bin;!PATH!"
    ) else (
        echo [ERROR] quartus_sh not found in PATH or C:\altera.
        echo Please ensure Quartus II 13.0 Web Edition is installed.
        pause
        goto MENU
    )
)
echo Running: quartus_sh -t tcl\run_flow.tcl
quartus_sh -t tcl\run_flow.tcl
python python\parse_reports.py
perl perl\aggregate_report.pl --log-dir logs --output logs\master_report.txt
pause
goto MENU

REM ==============================================================================
REM OPTION 4: VIEW LATEST REPORT
REM ==============================================================================
:VIEW_REPORT
cls
if exist "logs\master_report.txt" (
    type "logs\master_report.txt"
) else (
    echo [INFO] No report found yet. Run Option 1 first to generate one.
)
echo.
pause
goto MENU

:RUN_CUSTOM_ARGS
python python\uart_live_test.py %*
goto EXIT_SCRIPT

:SHOW_HELP
echo Usage:
echo   run.bat                   (Opens interactive menu)
echo   run.bat --ui              (Launches Web Control Panel UI in browser)
echo   run.bat --demo            (Runs Python and Perl simulation demo directly)
echo   run.bat --live            (Runs live hardware test on COM3)
echo   run.bat --download        (Starts direct terminal download of Quartus II 13.0sp1)
exit /b 0

:EXIT_SCRIPT
echo Exiting pipeline runner.
exit /b 0
