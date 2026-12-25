@echo off
REM Redirect to fpga_uart_pipeline\run_pipeline.bat
if exist "%~dp0fpga_uart_pipeline\run_pipeline.bat" (
    call "%~dp0fpga_uart_pipeline\run_pipeline.bat" %*
) else (
    echo [ERROR] Cannot find %~dp0fpga_uart_pipeline\run_pipeline.bat
    pause
)
