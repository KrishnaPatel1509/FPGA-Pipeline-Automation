@echo off
if exist "%~dp0fpga_uart_pipeline\ui.bat" (
    call "%~dp0fpga_uart_pipeline\ui.bat" %*
) else (
    call "%~dp0ui.bat" %*
)
