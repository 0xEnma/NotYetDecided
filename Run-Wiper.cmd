@echo off
setlocal EnableExtensions EnableDelayedExpansion

REM ── Sentinel flag check ───────────────────────────────────────────────────
REM Written to the USB after a successful wipe so WinPE reboots during
REM Windows Setup's multi-stage installation don't re-trigger the wiper.
set "SENTINEL=%~dp0SANITIZED.flag"

if exist "%SENTINEL%" (
    echo [God Drive] Disk already sanitized. Skipping wiper.
    goto :launch_setup
)

REM ── First boot: run the wiper ─────────────────────────────────────────────
echo [God Drive] Starting Disk Sanitization Tool...
call "%~dp0Sanitize-Disk.cmd"
set "WIPER_ERR=%ERRORLEVEL%"

if "%WIPER_ERR%"=="0" (
    REM Check if diskpart actually ran (disk was wiped, not just aborted by user)
    REM Sanitize-Disk.cmd exits 0 on both success AND user-abort, so we check
    REM for the sentinel to decide whether to proceed.
    REM The wiper writes nothing if aborted -- only launch setup if wipe succeeded.

    REM Ask if wipe actually completed
    echo.
    echo Did sanitization complete successfully? Press W to launch Windows Setup,
    set /p PROCEED=or any other key + Enter to stay on this screen: 
    if /i "!PROCEED!"=="W" (
        REM Write sentinel so next WinPE boot skips the wiper
        echo Sanitized by God Drive AutoProvision > "%SENTINEL%"
        goto :launch_setup
    ) else (
        echo Returning to sanitization tool...
        goto :eof
    )
) else (
    echo.
    echo [God Drive] Sanitization reported an error. Press any key to exit.
    pause >nul
    goto :eof
)

:launch_setup
echo.
echo [God Drive] Launching Windows Setup...
X:\sources\setup.exe
goto :eof

:eof
