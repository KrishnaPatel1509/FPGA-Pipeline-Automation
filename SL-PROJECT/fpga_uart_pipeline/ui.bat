@echo off
setlocal enabledelayedexpansion

title FPGA UART Pipeline Control Panel

if exist "%~dp0fpga_uart_pipeline" (
    cd /d "%~dp0fpga_uart_pipeline"
) else (
    cd /d "%~dp0"
)

echo ================================================================================
echo   LAUNCHING FPGA UART VERIFICATION WEB CONTROL PANEL
echo ================================================================================
echo.
echo   URL: http://127.0.0.1:8888
echo   Opening in your web browser...
echo   Keep this terminal window open while using the dashboard.
echo   Press Ctrl+C to stop the dashboard server.
echo.
echo ================================================================================

python python\dashboard_server.py
pause
