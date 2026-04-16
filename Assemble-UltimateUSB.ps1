param(
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-Section {
    param([string]$Message)
    Write-Host ""
    Write-Host "=============================================" -ForegroundColor Cyan
    Write-Host $Message -ForegroundColor Cyan
    Write-Host "=============================================" -ForegroundColor Cyan
}

function Invoke-Action {
    param(
        [string]$Description,
        [scriptblock]$Action
    )

    if ($DryRun) {
        Write-Host "[DRY-RUN] $Description" -ForegroundColor Yellow
        return
    }

    Write-Host "[*] $Description" -ForegroundColor Cyan
    & $Action
}

function Resolve-BrowserBackupFolder {
    param([string]$BaseDir)

    $candidates = @(
        (Join-Path $BaseDir "BrowserBackup"),
        (Join-Path $BaseDir "New folder\BrowserBackup")
    )

    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) {
            return $candidate
        }
    }

    return $null
}

function Require-File {
    param([string]$Path)

    if (-not (Test-Path $Path)) {
        throw "Required file not found: $Path"
    }
}

if (-not (Test-Administrator)) {
    Write-Warning "This script requires Administrator privileges."
    Write-Warning "Restart PowerShell as Administrator and run it again."
    Pause
    exit 1
}

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
Set-Location $ScriptDir

$LogDir = Join-Path $ScriptDir "logs"
if (-not (Test-Path $LogDir)) {
    New-Item -ItemType Directory -Path $LogDir | Out-Null
}

$TranscriptPath = Join-Path $LogDir ("Assemble-UltimateUSB-{0}.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
Start-Transcript -Path $TranscriptPath -Append | Out-Null

$isoMounted = $false
$mountedIsoPath = $null
$mountDir = Join-Path $ScriptDir "MountTemp"

try {
    Write-Section "Ultimate God Drive Assembler"
    if ($DryRun) {
        Write-Host "Dry-run mode is enabled. Destructive actions will be logged but not executed." -ForegroundColor Yellow
    }

    $SelectorScript = Join-Path $ScriptDir "Invoke-SoftwareSelector.ps1"
    $AppCatalog = Join-Path $ScriptDir "winutil_apps.json"
    $AppConfigPath = Join-Path $ScriptDir "apps-config.json"
    $BrowserImportScript = Join-Path $ScriptDir "Import-BrowserData.ps1"
    $BrowserBackupFolder = Resolve-BrowserBackupFolder -BaseDir $ScriptDir
    $ExtraToolsScript = Join-Path $ScriptDir "Add-ExtraTools.ps1"
    $ExtraToolsSrc = Join-Path $ScriptDir "ExtraTools"
    $SanitizerScript = Join-Path $ScriptDir "Sanitize-Disk.ps1"
    $RunWiperCmd = Join-Path $ScriptDir "Run-Wiper.cmd"
    $Phase3Script = Join-Path $ScriptDir "Phase3-SilentInstaller.ps1"
    $XmlTarget = Join-Path $ScriptDir "autounattend.xml"

    Require-File -Path $SanitizerScript
    Require-File -Path $RunWiperCmd
    Require-File -Path $Phase3Script

    Write-Section "Step 0 - Software Selection"
    if ((Test-Path $SelectorScript) -and (Test-Path $AppCatalog)) {
        Write-Host "Launching software selector..." -ForegroundColor Cyan
        & powershell.exe -ExecutionPolicy Bypass -NoProfile -File $SelectorScript -JsonPath $AppCatalog -OutConfig $AppConfigPath

        if (Test-Path $AppConfigPath) {
            $appData = Get-Content $AppConfigPath -Raw | ConvertFrom-Json
            $selectedCount = @($appData.selectedApps).Count
            Write-Host "[+] Saved application config with $selectedCount selections using $($appData.installPreference)." -ForegroundColor Green
        } else {
            Write-Warning "No apps-config.json was exported. Post-install app automation will be skipped."
        }
    } else {
        Write-Warning "Software selector or app catalog is missing. Skipping application pre-selection."
    }

    Write-Section "Step 1 - ISO Selection"
    Add-Type -AssemblyName System.Windows.Forms
    $OpenFileDialog = New-Object System.Windows.Forms.OpenFileDialog
    $OpenFileDialog.Filter = "ISO Files (*.iso)|*.iso|All Files (*.*)|*.*"
    $OpenFileDialog.Title = "Select your Windows 11 ISO"
    $OpenFileDialog.InitialDirectory = [Environment]::GetFolderPath("UserProfile") + "\Downloads"

    if ($OpenFileDialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
        throw "No ISO selected."
    }

    $IsoPath = $OpenFileDialog.FileName
    Write-Host "[+] Selected ISO: $IsoPath" -ForegroundColor Green

    Write-Section "Step 2 - Unattend XML"
    if (Test-Path $XmlTarget) {
        Write-Host "[+] Found autounattend.xml in the project root." -ForegroundColor Green
    } else {
        Write-Host "No autounattend.xml found." -ForegroundColor Yellow
        Write-Host "  i  = select an XML file generated elsewhere"
        Write-Host "  ii = run the local generator"
        $xmlChoice = Read-Host "Choice (i/ii)"

        if ($xmlChoice -eq "i") {
            $XmlBrowser = New-Object System.Windows.Forms.OpenFileDialog
            $XmlBrowser.Filter = "XML Files (*.xml)|*.xml"
            $XmlBrowser.Title = "Select autounattend.xml"
            $XmlBrowser.InitialDirectory = [Environment]::GetFolderPath("UserProfile") + "\Downloads"

            if ($XmlBrowser.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                Copy-Item $XmlBrowser.FileName $XmlTarget -Force
                Write-Host "[+] Copied custom autounattend.xml into the project root." -ForegroundColor Green
            } else {
                Write-Warning "No XML selected. Continuing without autounattend.xml."
                $XmlTarget = $null
            }
        } elseif ($xmlChoice -eq "ii") {
            & powershell.exe -ExecutionPolicy Bypass -NoProfile -File (Join-Path $ScriptDir "Generate-Unattend.ps1")
            if (-not (Test-Path $XmlTarget)) {
                Write-Warning "Generator did not produce autounattend.xml. Continuing without it."
                $XmlTarget = $null
            }
        } else {
            throw "Invalid unattend choice."
        }
    }

    Write-Section "Step 3 - USB Selection"
    $usbDrives = @(Get-Disk | Where-Object { $_.BusType -eq "USB" })
    if ($usbDrives.Count -eq 0) {
        throw "No USB drives found."
    }

    for ($i = 0; $i -lt $usbDrives.Count; $i++) {
        $disk = $usbDrives[$i]
        $sizeGb = [math]::Round($disk.Size / 1GB, 2)
        Write-Host ("[{0}] Disk {1} - {2} ({3} GB)" -f $i, $disk.Number, $disk.FriendlyName, $sizeGb)
    }

    $usbChoice = Read-Host "Select USB index to format"
    if ($usbChoice -notmatch '^\d+$') {
        throw "USB selection must be a numeric index."
    }

    $selectedUsb = $usbDrives[[int]$usbChoice]
    if ($null -eq $selectedUsb) {
        throw "Invalid USB selection."
    }

    Write-Host ""
    Write-Host "Selected disk summary:" -ForegroundColor Yellow
    Write-Host ("  Disk Number : {0}" -f $selectedUsb.Number)
    Write-Host ("  FriendlyName: {0}" -f $selectedUsb.FriendlyName)
    Write-Host ("  Size (GB)   : {0}" -f ([math]::Round($selectedUsb.Size / 1GB, 2)))
    Write-Host "This operation will ERASE the selected USB and create media that wipes internal drives on boot." -ForegroundColor Red

    $confirmYes = Read-Host "Type YES to continue"
    if ($confirmYes -cne "YES") {
        throw "Confirmation failed."
    }

    $confirmDisk = Read-Host ("Re-enter the disk number ({0}) to confirm" -f $selectedUsb.Number)
    if ($confirmDisk -ne [string]$selectedUsb.Number) {
        throw "Disk number confirmation failed."
    }

    Write-Section "Step 4 - USB Build"
    Invoke-Action -Description ("Clear USB disk {0}" -f $selectedUsb.Number) -Action {
        $selectedUsb | Clear-Disk -RemoveData -Confirm:$false
    }

    Invoke-Action -Description "Create active FAT32 partition on USB" -Action {
        $script:partition = $selectedUsb | New-Partition -UseMaximumSize -IsActive
        $null = $script:partition | Format-Volume -FileSystem FAT32 -NewFileSystemLabel "GOD_DRIVE" -Confirm:$false
    }

    if ($DryRun) {
        $UsbDriveLetter = "R:"
    } else {
        $UsbDriveLetter = "{0}:" -f (($partition | Get-Partition | Select-Object -ExpandProperty DriveLetter))
    }

    Invoke-Action -Description "Mount Windows ISO" -Action {
        $script:IsoMount = Mount-DiskImage -ImagePath $IsoPath -StorageType ISO -PassThru
        $script:isoMounted = $true
        $script:mountedIsoPath = $IsoPath
    }

    if ($DryRun) {
        $IsoLetter = "I:"
    } else {
        $IsoLetter = "{0}:" -f (($IsoMount | Get-Volume).DriveLetter)
    }

    Invoke-Action -Description "Copy ISO contents to USB (excluding install.wim/install.esd)" -Action {
        $robocopyParams = @(
            "$IsoLetter\",
            "$UsbDriveLetter\",
            "/E",
            "/XF",
            "install.wim",
            "install.esd",
            "/NDL",
            "/NJH",
            "/NJS",
            "/NC",
            "/NS",
            "/NP"
        )
        & robocopy @robocopyParams | Out-Null
        if ($LASTEXITCODE -ge 8) {
            throw "robocopy failed with exit code $LASTEXITCODE"
        }
    }

    $InstallWimPath = Join-Path "$IsoLetter\sources" "install.wim"
    if (-not $DryRun -and -not (Test-Path $InstallWimPath)) {
        $InstallWimPath = Join-Path "$IsoLetter\sources" "install.esd"
    }

    $DestSwmPath = Join-Path "$UsbDriveLetter\sources" "install.swm"
    Invoke-Action -Description "Split install image for FAT32 media" -Action {
        & dism /Split-Image /ImageFile:"$InstallWimPath" /SWMFile:"$DestSwmPath" /FileSize:3800 | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "DISM split-image failed with exit code $LASTEXITCODE"
        }
    }

    if ($XmlTarget -and (Test-Path $XmlTarget)) {
        Invoke-Action -Description "Copy autounattend.xml to USB root" -Action {
            Copy-Item $XmlTarget -Destination "$UsbDriveLetter\" -Force
        }
    }

    Write-Section "Step 5 - OEM Payload"
    $OemDir = Join-Path "$UsbDriveLetter\sources" '$OEM$\$1\Windows\Setup\Scripts'
    Invoke-Action -Description "Create OEM scripts directory" -Action {
        New-Item -ItemType Directory -Path $OemDir -Force | Out-Null
    }

    $SetupCompletePath = Join-Path $OemDir "SetupComplete.cmd"
    $SetupCompleteContent = @'
@echo off
echo [God Drive] Running Phase 3 Auto-Install...
powershell.exe -ExecutionPolicy Bypass -NoProfile -WindowStyle Hidden -File "%~dp0Phase3-SilentInstaller.ps1"
del /q "%~f0"
'@
    Invoke-Action -Description "Write SetupComplete.cmd" -Action {
        Set-Content -Path $SetupCompletePath -Value $SetupCompleteContent -Force -Encoding ASCII
    }

    foreach ($filePath in @($Phase3Script, $AppCatalog, $AppConfigPath, $BrowserImportScript)) {
        if ($filePath -and (Test-Path $filePath)) {
            Invoke-Action -Description ("Copy {0} to OEM payload" -f (Split-Path $filePath -Leaf)) -Action {
                Copy-Item $filePath $OemDir -Force
            }
        }
    }

    if ($BrowserBackupFolder) {
        $BrowserBackupDest = Join-Path $OemDir "BrowserBackup"
        Invoke-Action -Description ("Copy BrowserBackup from {0}" -f $BrowserBackupFolder) -Action {
            Copy-Item $BrowserBackupFolder $BrowserBackupDest -Recurse -Force
        }
    } else {
        Write-Host "[i] BrowserBackup folder not found. Browser restore will be skipped." -ForegroundColor Yellow
    }

    $addExtra = Read-Host "Do you want to pack extra tools (Git repos / portable apps)? (y/n)"
    if ($addExtra -eq "y") {
        if (-not (Test-Path $ExtraToolsScript)) {
            Write-Warning "Add-ExtraTools.ps1 not found. Skipping extra tools."
        } else {
            Invoke-Action -Description "Run extra tools packer" -Action {
                & powershell.exe -ExecutionPolicy Bypass -NoProfile -File $ExtraToolsScript -OutputDir $ScriptDir
            }
        }
    }

    if (Test-Path $ExtraToolsSrc) {
        $ExtraToolsDest = Join-Path $OemDir "ExtraTools"
        Invoke-Action -Description "Copy ExtraTools payload to OEM directory" -Action {
            Copy-Item $ExtraToolsSrc $ExtraToolsDest -Recurse -Force
        }
    } else {
        Write-Host "[i] No ExtraTools folder found. Skipping extra tools payload." -ForegroundColor Yellow
    }

    Write-Section "Step 6 - WinPE Injection"
    $BootWimPath = Join-Path "$UsbDriveLetter\sources" "boot.wim"
    if (-not $DryRun) {
        Require-File -Path $BootWimPath
    }

    Invoke-Action -Description "Create temporary WIM mount directory" -Action {
        if (Test-Path $mountDir) {
            Remove-Item -Path $mountDir -Recurse -Force
        }
        New-Item -ItemType Directory -Path $mountDir -Force | Out-Null
    }

    Invoke-Action -Description "Mount boot.wim index 2" -Action {
        & dism /Mount-Image /ImageFile:"$BootWimPath" /Index:2 /MountDir:"$mountDir" | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "DISM mount-image failed with exit code $LASTEXITCODE"
        }
    }

    Invoke-Action -Description "Copy sanitizer scripts into WinPE" -Action {
        Copy-Item $SanitizerScript (Join-Path $mountDir "Windows\System32\Sanitize-Disk.ps1") -Force
        Copy-Item $RunWiperCmd (Join-Path $mountDir "Windows\System32\Run-Wiper.cmd") -Force
    }

    $WinpeshlTarget = Join-Path $mountDir "Windows\System32\winpeshl.ini"
    $IniContent = @'
[LaunchApps]
%SYSTEMROOT%\System32\Run-Wiper.cmd
'@
    Invoke-Action -Description "Write winpeshl.ini for WinPE startup hook" -Action {
        Set-Content -Path $WinpeshlTarget -Value $IniContent -Force -Encoding ASCII
    }

    Invoke-Action -Description "Commit and unmount boot.wim" -Action {
        & dism /Unmount-Image /MountDir:"$mountDir" /Commit | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "DISM unmount-image failed with exit code $LASTEXITCODE"
        }
    }

    if (-not $DryRun) {
        $isoMounted = $false
        Dismount-DiskImage -ImagePath $IsoPath | Out-Null
    }

    if (Test-Path $mountDir) {
        Remove-Item -Path $mountDir -Recurse -Force
    }

    Write-Section "Build Complete"
    Write-Host "GOD DRIVE SUCCESSFULLY ASSEMBLED." -ForegroundColor Green
    Write-Host "USB target : $UsbDriveLetter"
    Write-Host "Transcript : $TranscriptPath"
    Write-Host "Booting from this media will launch the disk sanitizer before Windows Setup." -ForegroundColor Red
    $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown") | Out-Null
}
catch {
    Write-Error $_
    exit 1
}
finally {
    if (-not $DryRun -and $isoMounted -and $mountedIsoPath) {
        try {
            Dismount-DiskImage -ImagePath $mountedIsoPath | Out-Null
        } catch {
        }
    }

    if (Test-Path $mountDir) {
        try {
            Remove-Item -Path $mountDir -Recurse -Force
        } catch {
        }
    }

    try {
        Stop-Transcript | Out-Null
    } catch {
    }
}
