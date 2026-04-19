Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
Set-Location $ScriptDir

$requiredFiles = @(
    "Assemble-UltimateUSB.ps1",
    "Sanitize-Disk.cmd",
    "Run-Wiper.cmd",
    "Generate-Unattend.ps1",
    "Phase3-SilentInstaller.ps1",
    "Invoke-SoftwareSelector.ps1",
    "Export-BrowserData.ps1",
    "Import-BrowserData.ps1",
    "Add-ExtraTools.ps1",
    "winutil_apps.json",
    "README.md"
)

$scriptsToParse = @(
    "Assemble-UltimateUSB.ps1",
    "Generate-Unattend.ps1",
    "Phase3-SilentInstaller.ps1",
    "Invoke-SoftwareSelector.ps1",
    "Export-BrowserData.ps1",
    "Import-BrowserData.ps1",
    "Add-ExtraTools.ps1"
)

$failed = $false

Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "Ultimate God Drive Smoke Test" -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan

Write-Host ""
Write-Host "[1/3] Checking required files..." -ForegroundColor Cyan
foreach ($file in $requiredFiles) {
    $path = Join-Path $ScriptDir $file
    if (Test-Path $path) {
        Write-Host ("  [OK]   {0}" -f $file) -ForegroundColor Green
    } else {
        Write-Host ("  [FAIL] {0}" -f $file) -ForegroundColor Red
        $failed = $true
    }
}

Write-Host ""
Write-Host "[2/3] Parsing PowerShell scripts..." -ForegroundColor Cyan
foreach ($file in $scriptsToParse) {
    $path = Join-Path $ScriptDir $file
    if (-not (Test-Path $path)) {
        Write-Host ("  [SKIP] {0} (missing)" -f $file) -ForegroundColor Yellow
        continue
    }

    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors) | Out-Null

    if ($errors.Count -eq 0) {
        Write-Host ("  [OK]   {0}" -f $file) -ForegroundColor Green
    } else {
        Write-Host ("  [FAIL] {0}" -f $file) -ForegroundColor Red
        foreach ($error in $errors) {
            Write-Host ("         Line {0}, Col {1}: {2}" -f $error.Extent.StartLineNumber, $error.Extent.StartColumnNumber, $error.Message) -ForegroundColor DarkRed
        }
        $failed = $true
    }
}

Write-Host ""
Write-Host "[3/3] Reporting optional payloads..." -ForegroundColor Cyan
$optionalPaths = @(
    "autounattend.xml",
    "apps-config.json",
    "BrowserBackup",
    "New folder\BrowserBackup",
    "ExtraTools",
    "_Reference\winutil.ps1"
)

foreach ($item in $optionalPaths) {
    $path = Join-Path $ScriptDir $item
    if (Test-Path $path) {
        Write-Host ("  [INFO] Present: {0}" -f $item) -ForegroundColor Yellow
    } else {
        Write-Host ("  [INFO] Missing: {0}" -f $item) -ForegroundColor DarkGray
    }
}

Write-Host ""
if ($failed) {
    Write-Host "Smoke test FAILED." -ForegroundColor Red
    exit 1
}

Write-Host "Smoke test PASSED." -ForegroundColor Green
exit 0
