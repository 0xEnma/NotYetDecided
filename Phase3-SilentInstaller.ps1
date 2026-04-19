# Phase3-SilentInstaller.ps1 - runs at first user login via RunOnce
# ErrorActionPreference is NOT Stop at top level so errors are logged, not silent-crashed

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
$LogFile = Join-Path $ScriptDir "GodDrive-Install.log"
$ConfigFile = Join-Path $ScriptDir "apps-config.json"
$CatalogFile = Join-Path $ScriptDir "winutil_apps.json"

function Write-Log {
    param(
        [string]$Message,
        [string]$Level = "INFO"
    )

    $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[{0}][{1}] {2}" -f $stamp, $Level, $Message
    Add-Content -Path $LogFile -Value $line
    Write-Host $line
}

function Invoke-LoggedCommand {
    param(
        [string]$Description,
        [scriptblock]$Action
    )

    Write-Log $Description
    try {
        & $Action
        return $true
    } catch {
        Write-Log ("Failed: {0}" -f $_.Exception.Message) "ERROR"
        return $false
    }
}

function Resolve-Package {
    param(
        [pscustomobject]$Catalog,
        [string]$AppKey
    )

    return $Catalog.PSObject.Properties[$AppKey]
}

Write-Log "============================================="
Write-Log "God Drive - Phase 3 Silent Installer"
Write-Log "============================================="

if (-not (Test-Path $ConfigFile)) {
    Write-Log "apps-config.json not found. Skipping app install." "WARN"
    exit 0
}

if (-not (Test-Path $CatalogFile)) {
    Write-Log "winutil_apps.json not found. App IDs cannot be resolved - installs will be skipped." "WARN"
    # Don't exit - still try browser restore
}

$Config = Get-Content $ConfigFile -Raw | ConvertFrom-Json
$Catalog = Get-Content $CatalogFile -Raw | ConvertFrom-Json
$SelectedApps = @($Config.selectedApps)
$PackageManager = [string]$Config.installPreference

if ($SelectedApps.Count -eq 0) {
    Write-Log "No applications were selected. Skipping install phase." "WARN"
} else {
    Write-Log ("Package manager: {0}" -f $PackageManager)
    Write-Log ("Selected apps   : {0}" -f $SelectedApps.Count)

    Write-Log "Waiting up to 3 minutes for an active internet connection..."
    $maxWait = 180
    $waited = 0
    while (-not (Test-Connection 8.8.8.8 -Count 1 -Quiet -ErrorAction SilentlyContinue) -and $waited -lt $maxWait) {
        Start-Sleep -Seconds 5
        $waited += 5
    }
    if ($waited -ge $maxWait) {
        Write-Log "No internet connectivity detected after $maxWait seconds. Installations may fail!" "WARN"
    } else {
        Write-Log "Internet connectivity confirmed. Proceeding."
    }
}

if ($PackageManager -eq "chocolatey" -and -not (Get-Command choco -ErrorAction SilentlyContinue)) {
    $installedChoco = Invoke-LoggedCommand -Description "Installing Chocolatey..." -Action {
        Set-ExecutionPolicy Bypass -Scope Process -Force
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
        Invoke-Expression ((New-Object System.Net.WebClient).DownloadString("https://community.chocolatey.org/install.ps1"))
    }

    if (-not $installedChoco) {
        Write-Log "Chocolatey installation failed. Aborting." "ERROR"
        exit 1
    }
}

if ($PackageManager -eq "winget" -and -not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Write-Log "winget was not found. Waiting 30 seconds in case App Installer is still initializing." "WARN"
    Start-Sleep -Seconds 30
}

$successCount = 0
$failedApps = [System.Collections.Generic.List[string]]::new()

foreach ($appKey in $SelectedApps) {
    $catalogEntry = Resolve-Package -Catalog $Catalog -AppKey $appKey
    if (-not $catalogEntry) {
        Write-Log ("App key '{0}' not found in catalog. Skipping." -f $appKey) "WARN"
        continue
    }

    $app = $catalogEntry.Value
    $appName = [string]$app.content
    $wingetId = [string]$app.winget
    $chocoId = [string]$app.choco
    $installed = $false

    Write-Log ("Installing {0}" -f $appName)

    if ($PackageManager -eq "winget" -and $wingetId -and $wingetId -ne "na") {
        $installed = Invoke-LoggedCommand -Description ("winget install {0}" -f $wingetId) -Action {
            & winget install --id $wingetId --silent --accept-source-agreements --accept-package-agreements
        }
    } elseif ($PackageManager -eq "chocolatey" -and $chocoId -and $chocoId -ne "na") {
        $installed = Invoke-LoggedCommand -Description ("choco install {0}" -f $chocoId) -Action {
            & choco install $chocoId -y --no-progress
        }
    }

    if (-not $installed) {
        if ($PackageManager -eq "winget" -and $chocoId -and $chocoId -ne "na") {
            Write-Log ("Primary install path failed for {0}. Trying choco fallback." -f $appName) "WARN"
            $installed = Invoke-LoggedCommand -Description ("choco install {0}" -f $chocoId) -Action {
                & choco install $chocoId -y --no-progress
            }
        } elseif ($PackageManager -eq "chocolatey" -and $wingetId -and $wingetId -ne "na") {
            Write-Log ("Primary install path failed for {0}. Trying winget fallback." -f $appName) "WARN"
            $installed = Invoke-LoggedCommand -Description ("winget install {0}" -f $wingetId) -Action {
                & winget install --id $wingetId --silent --accept-source-agreements --accept-package-agreements
            }
        }
    }

    if ($installed) {
        $successCount++
    } else {
        $failedApps.Add($appName)
    }
}

Write-Log "============================================="
Write-Log ("Install success count: {0}" -f $successCount)
Write-Log ("Install failure count: {0}" -f $failedApps.Count)
if ($failedApps.Count -gt 0) {
    Write-Log ("Failed apps: {0}" -f ($failedApps -join ", ")) "WARN"
}
Write-Log "============================================="

$BrowserRestoreScript = Join-Path $ScriptDir "Import-BrowserData.ps1"
$BrowserBackupFolder = Join-Path $ScriptDir "BrowserBackup"
if ((Test-Path $BrowserRestoreScript) -and (Test-Path $BrowserBackupFolder)) {
    Write-Log "Browser backup detected. Launching browser restore."
    & powershell.exe -ExecutionPolicy Bypass -NoProfile -File $BrowserRestoreScript
} else {
    Write-Log "No browser restore payload found. Skipping." "INFO"
}

$ExtraToolsDir = Join-Path $ScriptDir "ExtraTools"
$ToolsConfig = Join-Path $ExtraToolsDir "tools-config.json"
if (Test-Path $ToolsConfig) {
    Write-Log "Extra tools manifest found. Restoring extra tools."
    $ToolCfg = Get-Content $ToolsConfig -Raw | ConvertFrom-Json

    if ($ToolCfg.InstallGit) {
        $GitInstaller = Join-Path $ExtraToolsDir "Git-Installer.exe"
        if (Test-Path $GitInstaller) {
            Invoke-LoggedCommand -Description "Installing Git silently..." -Action {
                $gitArgs = '/VERYSILENT /NORESTART /NOCANCEL /SP- /CLOSEAPPLICATIONS /COMPONENTS="icons,ext\reg\shellhere,assoc,assoc_sh"'
                Start-Process -FilePath $GitInstaller -ArgumentList $gitArgs -Wait
            } | Out-Null

            $env:PATH = [System.Environment]::GetEnvironmentVariable("PATH", "Machine") + ";" +
                [System.Environment]::GetEnvironmentVariable("PATH", "User")
        } else {
            Write-Log "Git installer payload is missing." "WARN"
        }
    }

    if ($ToolCfg.GitRepos -and $ToolCfg.GitRepos.Count -gt 0) {
        $DevDir = "C:\Dev"
        if (-not (Test-Path $DevDir)) {
            New-Item -ItemType Directory -Path $DevDir -Force | Out-Null
        }

        $GitReposDir = Join-Path $ExtraToolsDir "GitRepos"
        foreach ($repo in $ToolCfg.GitRepos) {
            $srcRepo = Join-Path $GitReposDir $repo.Name
            $destRepo = Join-Path $DevDir $repo.Name

            if (Test-Path $srcRepo) {
                Write-Log ("Restoring repo {0} to {1}" -f $repo.Name, $destRepo)
                Copy-Item $srcRepo $destRepo -Recurse -Force
            } else {
                Write-Log ("Repo payload missing: {0}" -f $repo.Name) "WARN"
            }
        }
    }

    if ($ToolCfg.PortableTools -and $ToolCfg.PortableTools.Count -gt 0) {
        Add-Type -AssemblyName System.IO.Compression.FileSystem

        $ToolsDir = "C:\Tools"
        $PortableDir = Join-Path $ExtraToolsDir "PortableTools"
        if (-not (Test-Path $ToolsDir)) {
            New-Item -ItemType Directory -Path $ToolsDir -Force | Out-Null
        }

        foreach ($tool in $ToolCfg.PortableTools) {
            $zipPath = Join-Path $PortableDir $tool.ZipFile
            $destPath = Join-Path $ToolsDir $tool.Name
            if (-not (Test-Path $zipPath)) {
                Write-Log ("Portable ZIP missing: {0}" -f $tool.ZipFile) "WARN"
                continue
            }

            if (Test-Path $destPath) {
                Remove-Item -Path $destPath -Recurse -Force
            }

            Write-Log ("Extracting {0} to {1}" -f $tool.Name, $destPath)
            try {
                [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $destPath)
            } catch {
                Write-Log ("Failed to extract {0}: {1}" -f $tool.Name, $_.Exception.Message) "ERROR"
            }
        }
    }
} else {
    Write-Log "No extra tools manifest found. Skipping." "INFO"
}

Write-Log "Phase 3 complete."
