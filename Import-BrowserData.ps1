<#
.SYNOPSIS
    Restores browser data on a fresh Windows installation.
.DESCRIPTION
    Injected into the $OEM$ folder by Assemble-UltimateUSB.ps1.
    Reads the BrowserBackup folder and restores:
      - Firefox  : Full profile (passwords, bookmarks, history, extensions)
      - Brave    : Bookmarks + pastes sync passphrase to clipboard, opens sync page
      - Chrome   : Restores bookmarks, shows sign-in reminder
      - Edge     : Restores bookmarks, shows sign-in reminder
#>

$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Definition
$BackupRoot = Join-Path $ScriptDir "BrowserBackup"
$LogFile    = Join-Path $ScriptDir "GodDrive-BrowserRestore.log"

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line  = "[$stamp][$Level] $Message"
    Add-Content -Path $LogFile -Value $line
    Write-Host $line
}

function Show-Notification {
    param([string]$Title, [string]$Message)
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show($Message, $Title, 
        [System.Windows.Forms.MessageBoxButtons]::OK, 
        [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
}

if (-not (Test-Path $BackupRoot)) {
    Write-Log "No BrowserBackup folder found at $BackupRoot. Skipping browser restore." "WARN"
    exit 0
}

Write-Log "============================================="
Write-Log "  God Drive - Browser Data Restore"
Write-Log "============================================="

# =========================================================================
# FIREFOX
# =========================================================================
$FirefoxBackup = Join-Path $BackupRoot "Firefox"

if (Test-Path $FirefoxBackup) {
    Write-Log "Firefox backup found. Waiting for Firefox profile directory to exist..."

    # Firefox must be installed first — wait up to 60s for it
    $ffRoot = "$env:APPDATA\Mozilla\Firefox\Profiles"
    $waited = 0
    while (-not (Test-Path $ffRoot) -and $waited -lt 60) {
        Start-Sleep -Seconds 5
        $waited += 5
    }

    if (-not (Test-Path $ffRoot)) {
        # Firefox not yet installed — launch it once so it creates a profile, then close it
        Write-Log "Firefox profile not found. Attempting to create default profile..." "WARN"
        $ffExe = "C:\Program Files\Mozilla Firefox\firefox.exe"
        if (Test-Path $ffExe) {
            $ff = Start-Process $ffExe -PassThru
            Start-Sleep -Seconds 8
            $ff | Stop-Process -Force
            Start-Sleep -Seconds 3
        }
    }

    $ffProfiles = Get-ChildItem $ffRoot -Directory -ErrorAction SilentlyContinue
    $backedUpProfiles = Get-ChildItem $FirefoxBackup -Directory

    if ($ffProfiles -and $backedUpProfiles) {
        # Restore into the first (default) profile Firefox created
        $targetProfile = $ffProfiles | Select-Object -First 1
        $sourceProfile  = $backedUpProfiles | Select-Object -First 1

        Write-Log "Restoring Firefox profile: $($sourceProfile.Name) -> $($targetProfile.FullName)"

        $restorable = @(
            "places.sqlite",
            "logins.json",
            "key4.db",
            "cert9.db",
            "prefs.js",
            "sessionstore.jsonlz4",
            "extensions.json",
            "addonStartup.json.lz4"
        )

        foreach ($file in $restorable) {
            $src = Join-Path $sourceProfile.FullName $file
            if (Test-Path $src) {
                Copy-Item $src $targetProfile.FullName -Force
                Write-Log "  [+] Restored Firefox: $file"
            }
        }

        # Restore extensions folder
        $extSrc = Join-Path $sourceProfile.FullName "extensions"
        if (Test-Path $extSrc) {
            Copy-Item $extSrc $targetProfile.FullName -Recurse -Force
            Write-Log "  [+] Restored Firefox: extensions folder"
        }

        Write-Log "Firefox: Profile restored successfully."
    } else {
        Write-Log "Firefox: Could not locate target profile to restore into." "WARN"
    }
} else {
    Write-Log "No Firefox backup found. Skipping."
}

# =========================================================================
# BRAVE — Restore bookmarks + paste sync passphrase
# =========================================================================
$BraveBackup = Join-Path $BackupRoot "Brave"

if (Test-Path $BraveBackup) {
    Write-Log "Brave backup found."

    $BraveProfileDir = "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data\Default"

    # Wait for Brave profile to appear (must be installed first via Phase3)
    $waited = 0
    while (-not (Test-Path $BraveProfileDir) -and $waited -lt 60) {
        Start-Sleep -Seconds 5
        $waited += 5
    }

    if (Test-Path $BraveProfileDir) {
        # Restore portable files
        foreach ($file in @("Bookmarks", "Preferences", "Favicons")) {
            $src = Join-Path $BraveBackup $file
            if (Test-Path $src) {
                Copy-Item $src $BraveProfileDir -Force
                Write-Log "  [+] Restored Brave: $file"
            }
        }

        # Handle Sync Passphrase
        $passFile = Join-Path $BraveBackup "brave_sync.key"
        if (Test-Path $passFile) {
            $passphrase = Get-Content $passFile -Raw -Encoding UTF8
            $passphrase = $passphrase.Trim()

            # Copy to clipboard so user can paste in one keystroke
            Set-Clipboard -Value $passphrase
            Write-Log "Brave sync passphrase copied to clipboard."

            # Display notification to guide user
            Show-Notification "Brave Sync Restore" @"
Your Brave Sync passphrase has been copied to your clipboard.

Steps to restore:
  1. Open Brave browser
  2. Go to Settings > Sync
  3. Click 'Enter Sync Code'
  4. Press Ctrl+V to paste your code
  5. Click Confirm

This will restore all your Brave data from the sync chain.
"@
            # Open Brave sync page directly
            Start-Process "brave://settings/braveSync/setup" -ErrorAction SilentlyContinue
            Write-Log "Brave sync settings page opened."
        } else {
            Write-Log "No Brave sync passphrase file found. Only bookmarks restored." "WARN"
        }
    } else {
        Write-Log "Brave profile directory not found after waiting. Is Brave installed?" "WARN"
    }
} else {
    Write-Log "No Brave backup found. Skipping."
}

# =========================================================================
# GOOGLE CHROME — Restore bookmarks, remind to sign in
# =========================================================================
$ChromeBackup = Join-Path $BackupRoot "Chrome"

if (Test-Path $ChromeBackup) {
    Write-Log "Chrome backup found."
    $ChromeProfileDir = "$env:LOCALAPPDATA\Google\Chrome\User Data\Default"

    $waited = 0
    while (-not (Test-Path $ChromeProfileDir) -and $waited -lt 60) {
        Start-Sleep -Seconds 5
        $waited += 5
    }

    if (Test-Path $ChromeProfileDir) {
        foreach ($file in @("Bookmarks", "Preferences")) {
            $src = Join-Path $ChromeBackup $file
            if (Test-Path $src) {
                Copy-Item $src $ChromeProfileDir -Force
                Write-Log "  [+] Restored Chrome: $file"
            }
        }
        Show-Notification "Chrome - Sign In Required" @"
Your Chrome bookmarks have been restored.

To restore your passwords, history, and extensions:
  1. Open Chrome
  2. Sign into your Google Account
  3. Allow sync — everything will download automatically
"@
        Write-Log "Chrome: Bookmarks restored. User notified to sign in."
    } else {
        Write-Log "Chrome profile not found. Is Chrome installed?" "WARN"
    }
} else {
    Write-Log "No Chrome backup found. Skipping."
}

# =========================================================================
# MICROSOFT EDGE — Restore bookmarks, remind to sign in
# =========================================================================
$EdgeBackup = Join-Path $BackupRoot "Edge"

if (Test-Path $EdgeBackup) {
    Write-Log "Edge backup found."
    $EdgeProfileDir = "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default"

    $waited = 0
    while (-not (Test-Path $EdgeProfileDir) -and $waited -lt 60) {
        Start-Sleep -Seconds 5
        $waited += 5
    }

    if (Test-Path $EdgeProfileDir) {
        foreach ($file in @("Bookmarks", "Preferences")) {
            $src = Join-Path $EdgeBackup $file
            if (Test-Path $src) {
                Copy-Item $src $EdgeProfileDir -Force
                Write-Log "  [+] Restored Edge: $file"
            }
        }
        Show-Notification "Edge - Sign In Required" @"
Your Edge bookmarks have been restored.

To restore your passwords, history, and extensions:
  1. Open Microsoft Edge
  2. Sign into your Microsoft Account
  3. Allow sync — everything will download automatically
"@
        Write-Log "Edge: Bookmarks restored. User notified to sign in."
    } else {
        Write-Log "Edge profile not found. Is Edge installed?" "WARN"
    }
} else {
    Write-Log "No Edge backup found. Skipping."
}

# =========================================================================
# Cleanup — overwrite and delete the passphrase file for security
# =========================================================================
$passToClean = Join-Path $BraveBackup "brave_sync.key"
if (Test-Path $passToClean) {
    # Overwrite with garbage before deleting so recovery tools can't find it
    Set-Content -Path $passToClean -Value ("X" * 512) -Force
    Remove-Item $passToClean -Force
    Write-Log "Brave sync passphrase file securely deleted."
}

Write-Log "============================================="
Write-Log "  Browser restore complete."
Write-Log "  Log: $LogFile"
Write-Log "============================================="
