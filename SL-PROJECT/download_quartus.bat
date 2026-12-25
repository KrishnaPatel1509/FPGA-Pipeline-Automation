@echo off
setlocal enabledelayedexpansion

REM ==============================================================================
REM FILE        : download_quartus.bat
REM PURPOSE     : Direct Terminal Downloader for Quartus II Web Edition 13.0sp1
REM SUPPORTS    : Cyclone IV (DE2-115) and Cyclone II (DE2)
REM ==============================================================================

title Quartus II 13.0sp1 Direct Terminal Downloader

set "TARGET_DIR=E:\krishna"
set "ISO_NAME=Quartus-web-13.0.1.232.iso"
set "TARGET_FILE=%TARGET_DIR%\%ISO_NAME%"
set "DOWNLOAD_URL=https://archive.org/download/quartus-web-13.0.1.232/Quartus-web-13.0.1.232.iso"

cls
echo ================================================================================
echo   QUARTUS II 13.0sp1 WEB EDITION -- DIRECT TERMINAL DOWNLOADER
echo ================================================================================
echo.
echo   Target Device : Cyclone IV (EP4CE115) ^& Cyclone II (EP2C35)
echo   Save Location : %TARGET_FILE%
echo   Download Size : ~7.4 GB (Complete Official DVD ISO with all device files)
echo.
echo   Features:
echo     - Direct download (No Intel login required)
echo     - Resumable: If connection drops, re-run to resume where you left off
echo.
echo ================================================================================

if exist "%TARGET_FILE%" (
    echo [INFO] Existing file found: %TARGET_FILE%
    echo Checking if download is already complete or resuming...
)

echo.
echo Starting direct terminal download with curl...
echo (Press Ctrl+C at any time to pause)
echo.

curl.exe -L -C - -# -o "%TARGET_FILE%" "%DOWNLOAD_URL%"

if %ERRORLEVEL% EQU 0 (
    echo.
    echo ================================================================================
    echo   [SUCCESS] DOWNLOAD COMPLETE!
    echo ================================================================================
    echo   File saved to: %TARGET_FILE%
    echo.
    echo   NEXT STEPS TO INSTALL:
    echo     1. Open File Explorer to E:\krishna
    echo     2. Right-click '%ISO_NAME%' and click 'Mount'
    echo     3. Run 'setup.exe' inside the mounted drive
    echo     4. Make sure 'Cyclone IV' device support is checked
    echo     5. Install to default path: C:\altera\13.0sp1
    echo.
    echo   After install, run: .\run.bat (Option 3) to compile your Verilog!
    echo ================================================================================
) else (
    echo.
    echo [!] Download was interrupted or failed.
    echo Re-run 'download_quartus.bat' to resume download.
)

pause
