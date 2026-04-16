@echo off
echo Starting Disk Sanitization Tool...
:: Bypass execution policy temporarily so the script can run seamlessly in WinPE
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0Sanitize-Disk.ps1"
echo "Sanitization complete. Launching Windows Setup..."
X:\setup.exe
