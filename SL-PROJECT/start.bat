@echo off
if exist "%~dp0fpga_uart_pipeline\start.bat" (
    call "%~dp0fpga_uart_pipeline\start.bat" %*
) else (
    call "%~dp0start.bat" %*
)
