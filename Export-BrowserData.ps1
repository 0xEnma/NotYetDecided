#Requires -Version 5.1
<#
.SYNOPSIS
    Exports browser data from the current machine onto a target folder (e.g. USB).
.DESCRIPTION
    Run this script ON THE MACHINE YOU PLAN TO WIPE before using the God Drive.
    - Detects which browsers are installed.
    - Asks user whether to back up each detected browser before touching anything.
    - Handles:
        Firefox  : Full profile (bookmarks, history, passwords, extensions)
        Brave    : Bookmarks + prompts user for sync passphrase
        Chrome   : Bookmarks (passwords live in Google account)
        Edge     : Bookmarks (passwords live in Microsoft account)
#>

Add-Type -AssemblyName System.Windows.Forms

# -------------------------------------------------------------------------
# Browser detection map
# -------------------------------------------------------------------------
$Browsers = [ordered]@{
    Firefox = @{
        Label      = "Mozilla Firefox"
        ProfileDir = "$env:APPDATA\Mozilla\Firefox\Profiles"
        ExePaths   = @(
            "C:\Program Files\Mozilla Firefox\firefox.exe",
            "C:\Program Files (x86)\Mozilla Firefox\firefox.exe"
        )
    }
    Brave   = @{
        Label      = "Brave Browser"
        ProfileDir = "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data\Default"
        ExePaths   = @(
            "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\Application\brave.exe"
        )
    }
    Chrome  = @{
        Label      = "Google Chrome"
        ProfileDir = "$env:LOCALAPPDATA\Google\Chrome\User Data\Default"
        ExePaths   = @(
            "C:\Program Files\Google\Chrome\Application\chrome.exe",
            "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe"
        )
    }
    Edge    = @{
        Label      = "Microsoft Edge"
        ProfileDir = "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default"
        ExePaths   = @(
            "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            "C:\Program Files\Microsoft\Edge\Application\msedge.exe"
        )
    }
}

# -------------------------------------------------------------------------
# Detect which browsers are installed
# -------------------------------------------------------------------------
Write-Host ""
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "      God Drive - Browser Data Exporter      " -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "[*] Scanning for installed browsers..." -ForegroundColor Cyan
Write-Host ""

$DetectedBrowsers = [ordered]@{}

foreach ($key in $Browsers.Keys) {
    $b = $Browsers[$key]
    $exeFound = $b.ExePaths | Where-Object { Test-Path $_ } | Select-Object -First 1
    $profFound = Test-Path $b.ProfileDir

    if ($exeFound -or $profFound) {
        $DetectedBrowsers[$key] = $b
        Write-Host "  [FOUND] $($b.Label)" -ForegroundColor Green
    }
    else {
        Write-Host "  [----]  $($b.Label) - not installed, skipping." -ForegroundColor DarkGray
    }
}

if ($DetectedBrowsers.Count -eq 0) {
    Write-Warning "No supported browsers detected on this machine. Nothing to export."
    Pause
    exit 0
}

Write-Host ""

# -------------------------------------------------------------------------
# Ask user which browsers to back up
# -------------------------------------------------------------------------
Write-Host "The following browsers were detected. Select which ones to back up:" -ForegroundColor Yellow
Write-Host ""

$ToBacked = [ordered]@{}

foreach ($key in $DetectedBrowsers.Keys) {
    $b = $DetectedBrowsers[$key]
    $label = $b["Label"]
    $choice = Read-Host "  Back up $label? (y/n)"
    if ($choice -match '^(?i)y(es)?$') {
        $ToBacked[$key] = $b
    }
}

if ($ToBacked.Count -eq 0) {
    Write-Host ""
    Write-Host "No browsers selected for backup. Exiting." -ForegroundColor Yellow
    Pause
    exit 0
}

# -------------------------------------------------------------------------
# Pick destination folder
# -------------------------------------------------------------------------
Write-Host ""
Write-Host "Choose where to save the browser backup:" -ForegroundColor Cyan
Write-Host "  1. Use this toolkit folder"
Write-Host "  2. Browse for another destination"
Write-Host ""
$destinationChoice = Read-Host "Enter option (1 or 2) [Default: 1]"

if ([string]::IsNullOrWhiteSpace($destinationChoice)) {
    $destinationChoice = "1"
}

if ($destinationChoice -eq "1") {
    $SelectedRoot = $PSScriptRoot
    Write-Host "[+] Using toolkit folder: $SelectedRoot" -ForegroundColor Green
}
elseif ($destinationChoice -eq "2") {
    Write-Host "[*] Select the destination folder for the browser backup..." -ForegroundColor Cyan

    $folderBrowser = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderBrowser.Description = "Select destination for browser backup (e.g. your God Drive USB)"
    $folderBrowser.ShowNewFolderButton = $true

    if ($folderBrowser.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
        Write-Warning "No destination selected. Exiting."
        exit
    }

    $SelectedRoot = $folderBrowser.SelectedPath
}
else {
    Write-Warning "Invalid destination choice. Exiting."
    exit
}

$BackupRoot = Join-Path $SelectedRoot "BrowserBackup"
New-Item -ItemType Directory -Path $BackupRoot -Force | Out-Null
Write-Host "[+] Backup destination: $BackupRoot" -ForegroundColor Green
Write-Host ""

$Summary = [System.Collections.Generic.List[string]]::new()

# =========================================================================
# FIREFOX
# =========================================================================
if ($ToBacked.ContainsKey("Firefox")) {
    Write-Host "[Firefox] Starting backup..." -ForegroundColor Cyan
    $FirefoxProfilesRoot = $ToBacked["Firefox"].ProfileDir
    $ffProfiles = Get-ChildItem $FirefoxProfilesRoot -Directory -ErrorAction SilentlyContinue

    if (-not $ffProfiles) {
        Write-Warning "  Firefox installed but no profiles found. Skipping."
    }
    else {
        foreach ($profile in $ffProfiles) {
            $destFF = Join-Path $BackupRoot "Firefox\$($profile.Name)"
            New-Item -ItemType Directory -Path $destFF -Force | Out-Null

            $filesToCopy = @(
                "places.sqlite",
                "logins.json",
                "key4.db",
                "cert9.db",
                "prefs.js",
                "sessionstore.jsonlz4",
                "extensions.json",
                "addonStartup.json.lz4"
            )

            foreach ($file in $filesToCopy) {
                $src = Join-Path $profile.FullName $file
                if (Test-Path $src) {
                    Copy-Item $src $destFF -Force
                    Write-Host "  [+] Copied $file" -ForegroundColor Green
                }
            }

            $extSrc = Join-Path $profile.FullName "extensions"
            if (Test-Path $extSrc) {
                Copy-Item $extSrc $destFF -Recurse -Force
                Write-Host "  [+] Copied extensions folder" -ForegroundColor Green
            }
        }
        $Summary.Add("Firefox: Full profile backed up (passwords, bookmarks, history, extensions)")
    }
    Write-Host ""
}

# =========================================================================
# BRAVE
# =========================================================================
if ($ToBacked.ContainsKey("Brave")) {
    Write-Host "[Brave] Starting backup..." -ForegroundColor Cyan
    $BraveProfileDir = $ToBacked["Brave"].ProfileDir

    $destBrave = Join-Path $BackupRoot "Brave"
    New-Item -ItemType Directory -Path $destBrave -Force | Out-Null

    foreach ($file in @("Bookmarks", "Preferences", "Favicons")) {
        $src = Join-Path $BraveProfileDir $file
        if (Test-Path $src) {
            Copy-Item $src $destBrave -Force
            Write-Host "  [+] Copied $file" -ForegroundColor Green
        }
    }

    Write-Host ""
    Write-Host "  [Brave Sync Passphrase]" -ForegroundColor Yellow
    Write-Host "  Brave passwords are tied to your Sync Chain, not a cloud account."
    Write-Host "  To get your sync code: Brave -> Settings -> Sync -> Manage Sync -> Show Code"
    Write-Host ""

    $openBrave = Read-Host "  Open Brave Sync settings now for you? (y/n)"
    if ($openBrave -match '^(?i)y(es)?$') {
        $braveExe = $ToBacked["Brave"].ExePaths | Where-Object { Test-Path $_ } | Select-Object -First 1
        if ($braveExe) {
            Start-Process -FilePath $braveExe -ArgumentList "brave://settings/braveSync/setup" -ErrorAction SilentlyContinue
        } else {
            Start-Process "brave://settings/braveSync/setup" -ErrorAction SilentlyContinue
        }
        Write-Host "  Brave opened. Copy your 25-word code, then come back here." -ForegroundColor Yellow
        Read-Host "  Press ENTER when you are ready to paste"
    }

    Write-Host "  Paste your 25-word Brave Sync code (words separated by spaces):"
    $BravePassphrase = Read-Host "  Passphrase"

    # do/while used as a break-out block (PowerShell has no goto)
    do {
        if (-not $BravePassphrase -or $BravePassphrase.Trim().Length -eq 0) {
            Write-Warning "  No passphrase entered. Only bookmarks will be restored."
            $Summary.Add("Brave: Bookmarks backed up only (no passphrase provided)")
            break
        }

        $wordCount = ($BravePassphrase.Trim() -split '\s+').Count
        if ($wordCount -ne 25) {
            Write-Warning "  Expected 25 words, got $wordCount. Double-check your sync code."
            $retry = Read-Host "  Save anyway? (y/n)"
            if ($retry -notmatch '^(?i)y(es)?$') {
                Write-Host "  Skipping passphrase save." -ForegroundColor Yellow
                $Summary.Add("Brave: Bookmarks backed up only (passphrase skipped)")
                break
            }
        }

        $passFile = Join-Path $destBrave "brave_sync.key"
        Set-Content -Path $passFile -Value $BravePassphrase.Trim() -Encoding UTF8
        Write-Host "  [+] Sync passphrase saved." -ForegroundColor Green
        $Summary.Add("Brave: Bookmarks + Sync passphrase backed up")

    } while ($false)

    Write-Host ""
}

# =========================================================================
# GOOGLE CHROME
# =========================================================================
if ($ToBacked.ContainsKey("Chrome")) {
    Write-Host "[Chrome] Starting backup..." -ForegroundColor Cyan
    $ChromeProfileDir = $ToBacked["Chrome"].ProfileDir

    $destChrome = Join-Path $BackupRoot "Chrome"
    New-Item -ItemType Directory -Path $destChrome -Force | Out-Null

    foreach ($file in @("Bookmarks", "Preferences")) {
        $src = Join-Path $ChromeProfileDir $file
        if (Test-Path $src) {
            Copy-Item $src $destChrome -Force
            Write-Host "  [+] Copied $file" -ForegroundColor Green
        }
    }

    Write-Host "  [i] Chrome passwords live in your Google account - they auto-sync after sign-in." -ForegroundColor DarkGray
    $Summary.Add("Chrome: Bookmarks backed up. Sign into Google account after reinstall to restore passwords + history.")
    Write-Host ""
}

# =========================================================================
# MICROSOFT EDGE
# =========================================================================
if ($ToBacked.ContainsKey("Edge")) {
    Write-Host "[Edge] Starting backup..." -ForegroundColor Cyan
    $EdgeProfileDir = $ToBacked["Edge"].ProfileDir

    $destEdge = Join-Path $BackupRoot "Edge"
    New-Item -ItemType Directory -Path $destEdge -Force | Out-Null

    foreach ($file in @("Bookmarks", "Preferences")) {
        $src = Join-Path $EdgeProfileDir $file
        if (Test-Path $src) {
            Copy-Item $src $destEdge -Force
            Write-Host "  [+] Copied $file" -ForegroundColor Green
        }
    }

    Write-Host "  [i] Edge passwords live in your Microsoft account - they auto-sync after sign-in." -ForegroundColor DarkGray
    $Summary.Add("Edge: Bookmarks backed up. Sign into Microsoft account after reinstall to restore passwords + history.")
    Write-Host ""
}

# =========================================================================
# SUMMARY
# =========================================================================
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "  Export Complete! Summary:" -ForegroundColor Green
Write-Host "=============================================" -ForegroundColor Cyan
foreach ($line in $Summary) {
    Write-Host "  - $line" -ForegroundColor White
}
Write-Host ""
Write-Host "  Backup saved to : $BackupRoot" -ForegroundColor Yellow
Write-Host "  IMPORTANT: Keep this drive safe. Do NOT share it." -ForegroundColor Red
Write-Host ""
Pause
