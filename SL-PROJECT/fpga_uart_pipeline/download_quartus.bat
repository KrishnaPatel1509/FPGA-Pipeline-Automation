@echo off
if exist "%~dp0..\download_quartus.bat" (
    call "%~dp0..\download_quartus.bat" %*
) else (
    call "%~dp0download_quartus.bat" %*
)
