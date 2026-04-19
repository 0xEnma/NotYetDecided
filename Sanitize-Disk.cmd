@echo off
setlocal EnableExtensions EnableDelayedExpansion

echo.
echo =============================================
echo      AUTOMATED DISK SANITIZER - GOD DRIVE
echo =============================================
echo All data on the selected disk will be permanently
echo and irrecoverably destroyed (clean all).
echo.

REM ── Step 1: List all disks via diskpart ───────────────────────────────────
set "DP_LIST=%TEMP%\goddrive-list-disk.txt"
> "%DP_LIST%" (
    echo list disk
)

echo Current disk layout:
echo.
diskpart /s "%DP_LIST%"
del /q "%DP_LIST%" >nul 2>&1

echo.
echo Review the list above and identify the target installation disk.
echo Do NOT select the USB drive (usually the smallest drive in the list).
echo.

REM ── Step 2: Ask user to select a disk ─────────────────────────────────────
:ask_disk
set "DISKNUM="
set /p DISKNUM=Enter the disk NUMBER to sanitize: 

REM Strip any accidental spaces by checking if set
if not defined DISKNUM (
    echo [ERROR] No input received. Please enter a disk number.
    goto :ask_disk
)

REM ── Step 3: Two-factor confirmation ───────────────────────────────────────
echo.
echo You selected Disk %DISKNUM%.
echo ALL DATA ON DISK %DISKNUM% WILL BE PERMANENTLY AND IRRECOVERABLY DESTROYED.
echo.

set "CONSENT="
set /p CONSENT=Type YES (all caps) to confirm: 
if not "%CONSENT%"=="YES" (
    echo Sanitization aborted. No changes made.
    goto :eof_success
)

echo.
set "RECONFIRM="
set /p RECONFIRM=Re-enter disk number to confirm: 
if not "%RECONFIRM%"=="%DISKNUM%" (
    echo [ERROR] Disk number mismatch. Aborting for safety.
    goto :eof_success
)

REM ── Step 4: Execute sanitization ──────────────────────────────────────────
set "DP_CLEAN=%TEMP%\goddrive-clean-disk.txt"
> "%DP_CLEAN%" (
    echo select disk %DISKNUM%
    echo detail disk
    echo clean all
    echo convert gpt
)

echo.
echo Wiping Disk %DISKNUM%... (this may take a long time on HDDs)
diskpart /s "%DP_CLEAN%"
set "DPART_ERR=%ERRORLEVEL%"
del /q "%DP_CLEAN%" >nul 2>&1

if "%DPART_ERR%"=="0" (
    echo.
    echo [OK] Disk %DISKNUM% sanitized and converted to GPT successfully.
    exit /b 0
) else (
    echo.
    echo [ERROR] diskpart returned error %DPART_ERR%. Sanitization may have failed.
    echo         Please check the output above.
    exit /b 1
)

:eof_success
exit /b 0
