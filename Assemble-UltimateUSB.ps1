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

function Test-VhdTargetDisk {
    param([object]$Disk)

    if ($Disk.BusType -eq "File Backed Virtual") {
        return $true
    }

    if ($Disk.PSObject.Properties.Name -contains "Location") {
        $location = [string]$Disk.Location
        if ($location -match '\.vhdx?$') {
            return $true
        }
    }

    return $false
}

function Get-EligibleTargetDisks {
    $results = [System.Collections.Generic.List[object]]::new()
    $seenDiskNumbers = [System.Collections.Generic.HashSet[int]]::new()

    foreach ($disk in Get-Disk | Where-Object { $_.OperationalStatus -eq "Online" }) {
        $targetType = $null

        if ($disk.BusType -eq "USB") {
            $targetType = "USB"
        }
        elseif (Test-VhdTargetDisk -Disk $disk) {
            $targetType = "VHD"
        }

        if (-not $targetType) {
            continue
        }

        if ($seenDiskNumbers.Add([int]$disk.Number)) {
            $results.Add([PSCustomObject]@{
                    Disk       = $disk
                    TargetType = $targetType
                })
        }
    }

    return @($results)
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
$bootWimWorkDir = Join-Path $env:TEMP "GodDrive_BootWimWork"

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
    $SanitizerScript = Join-Path $ScriptDir "Sanitize-Disk.cmd"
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
        }
        else {
            Write-Warning "No apps-config.json was exported. Post-install app automation will be skipped."
        }
    }
    else {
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
    $hasExistingXml = Test-Path $XmlTarget
    if ($hasExistingXml) {
        Write-Host "[+] Found autounattend.xml in the project root." -ForegroundColor Green
        Write-Host "Choose how to handle it:" -ForegroundColor Cyan
        Write-Host "  1 = Use the existing autounattend.xml"
        Write-Host "  2 = Select a different XML file"
        Write-Host "  3 = Run the local generator"
        Write-Host "  4 = Continue without autounattend.xml"
        $xmlChoice = Read-Host "Choice (1/2/3/4) [Default: 1]"

        if ([string]::IsNullOrWhiteSpace($xmlChoice)) {
            $xmlChoice = "1"
        }
    }
    else {
        Write-Host "No autounattend.xml found." -ForegroundColor Yellow
        Write-Host "Choose how to continue:" -ForegroundColor Cyan
        Write-Host "  1 = Select an XML file"
        Write-Host "  2 = Run the local generator"
        Write-Host "  3 = Continue without autounattend.xml"
        $xmlChoice = Read-Host "Choice (1/2/3) [Default: 2]"

        if ([string]::IsNullOrWhiteSpace($xmlChoice)) {
            $xmlChoice = "2"
        }
    }

    if ($hasExistingXml -and $xmlChoice -eq "1") {
        Write-Host "[+] Using existing autounattend.xml." -ForegroundColor Green
    }
    elseif (($hasExistingXml -and $xmlChoice -eq "2") -or ((-not $hasExistingXml) -and $xmlChoice -eq "1")) {
        $XmlBrowser = New-Object System.Windows.Forms.OpenFileDialog
        $XmlBrowser.Filter = "XML Files (*.xml)|*.xml"
        $XmlBrowser.Title = "Select autounattend.xml"
        $XmlBrowser.InitialDirectory = [Environment]::GetFolderPath("UserProfile") + "\Downloads"

        if ($XmlBrowser.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            Copy-Item $XmlBrowser.FileName $XmlTarget -Force
            Write-Host "[+] Copied selected autounattend.xml into the project root." -ForegroundColor Green
        }
        else {
            Write-Warning "No XML selected. Continuing without autounattend.xml."
            $XmlTarget = $null
        }
    }
    elseif (($hasExistingXml -and $xmlChoice -eq "3") -or ((-not $hasExistingXml) -and $xmlChoice -eq "2")) {
        & powershell.exe -ExecutionPolicy Bypass -NoProfile -File (Join-Path $ScriptDir "Generate-Unattend.ps1")
        if (-not (Test-Path $XmlTarget)) {
            Write-Warning "Generator did not produce autounattend.xml. Continuing without it."
            $XmlTarget = $null
        }
    }
    elseif (($hasExistingXml -and $xmlChoice -eq "4") -or ((-not $hasExistingXml) -and $xmlChoice -eq "3")) {
        Write-Warning "Continuing without autounattend.xml."
        $XmlTarget = $null
    }
    else {
        throw "Invalid unattend choice."
    }

    Write-Section "Step 3 - Target Selection"
    $eligibleTargets = @(Get-EligibleTargetDisks)
    if ($eligibleTargets.Count -eq 0) {
        throw "No eligible USB or VHD/VHDX target disks found."
    }

    Write-Host "Scanning for eligible target drives..." -ForegroundColor Cyan
    for ($i = 0; $i -lt $eligibleTargets.Count; $i++) {
        $target = $eligibleTargets[$i]
        $disk = $target.Disk
        $sizeGb = [math]::Round($disk.Size / 1GB, 2)
        $label = if ($target.TargetType -eq "VHD" -and $disk.Location) {
            Split-Path -Leaf ([string]$disk.Location)
        }
        else {
            $disk.FriendlyName
        }
        Write-Host ("   [{0}] [{1}] Disk {2}: {3} ({4} GB)" -f $i, $target.TargetType, $disk.Number, $label, $sizeGb)
    }

    $targetChoice = Read-Host "Select drive to FORMAT and turn into God Drive (e.g. 0)"
    if ($targetChoice -notmatch '^\d+$') {
        throw "Target selection must be a numeric index."
    }

    $selectedTarget = $eligibleTargets[[int]$targetChoice]
    if ($null -eq $selectedTarget) {
        throw "Invalid target selection."
    }
    $selectedDisk = $selectedTarget.Disk

    Write-Host ""
    Write-Host "Selected target summary:" -ForegroundColor Yellow
    Write-Host ("  Type        : {0}" -f $selectedTarget.TargetType)
    Write-Host ("  Disk Number : {0}" -f $selectedDisk.Number)
    Write-Host ("  FriendlyName: {0}" -f $selectedDisk.FriendlyName)
    if ($selectedDisk.Location) {
        Write-Host ("  Location    : {0}" -f $selectedDisk.Location)
    }
    Write-Host ("  Size (GB)   : {0}" -f ([math]::Round($selectedDisk.Size / 1GB, 2)))
    Write-Host "This operation will ERASE the selected target and create media that wipes internal drives on boot." -ForegroundColor Red

    $confirmYes = Read-Host "Type YES to continue"
    if ($confirmYes -cne "YES") {
        throw "Confirmation failed."
    }

    $confirmDisk = Read-Host ("Re-enter the disk number ({0}) to confirm" -f $selectedDisk.Number)
    if ($confirmDisk -ne [string]$selectedDisk.Number) {
        throw "Disk number confirmation failed."
    }

    Write-Section "Step 4 - Target Build"
    Invoke-Action -Description ("Clear target disk {0}" -f $selectedDisk.Number) -Action {
        $diskBeforeClear = Get-Disk -Number $selectedDisk.Number -ErrorAction Stop
        if ($diskBeforeClear.PartitionStyle -ne "RAW") {
            Clear-Disk -Number $selectedDisk.Number -RemoveData -Confirm:$false -ErrorAction Stop
        }
    }

    Invoke-Action -Description "Create FAT32 partition on target" -Action {
        $currentDisk = Get-Disk -Number $selectedDisk.Number -ErrorAction Stop

        if ($currentDisk.PartitionStyle -eq "RAW") {
            $partitionStyle = if ($selectedTarget.TargetType -eq "VHD") { "GPT" } else { "MBR" }
            Initialize-Disk -Number $selectedDisk.Number -PartitionStyle $partitionStyle -ErrorAction Stop | Out-Null
            $currentDisk = Get-Disk -Number $selectedDisk.Number -ErrorAction Stop
        }

        $partitionParams = @{
            DiskNumber        = $selectedDisk.Number
            UseMaximumSize    = $true
            AssignDriveLetter = $true
            ErrorAction       = "Stop"
        }

        if ($selectedTarget.TargetType -eq "USB" -and $currentDisk.PartitionStyle -eq "MBR") {
            $partitionParams.IsActive = $true
        }

        $script:partition = New-Partition @partitionParams
        $null = $script:partition | Format-Volume -FileSystem FAT32 -NewFileSystemLabel "GOD_DRIVE" -Confirm:$false -ErrorAction Stop
    }

    if ($DryRun) {
        $UsbDriveLetter = "R:"
    }
    else {
        $UsbDriveLetter = "{0}:" -f (($partition | Get-Partition | Select-Object -ExpandProperty DriveLetter))
    }

    Invoke-Action -Description "Mount Windows ISO" -Action {
        $script:IsoMount = Mount-DiskImage -ImagePath $IsoPath -StorageType ISO -PassThru
        $script:isoMounted = $true
        $script:mountedIsoPath = $IsoPath
    }

    if ($DryRun) {
        $IsoLetter = "I:"
    }
    else {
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
echo [God Drive] SetupComplete.cmd started at %DATE% %TIME% >> "C:\ProgramData\GodDrive-Setup.log"

mkdir "C:\ProgramData\GodDrive" 2>nul
echo [God Drive] Copying Phase 3 payload... >> "C:\ProgramData\GodDrive-Setup.log"
xcopy /E /H /Y /I "%~dp0*" "C:\ProgramData\GodDrive\" >> "C:\ProgramData\GodDrive-Setup.log"
if errorlevel 1 (
    echo [God Drive] ERROR: xcopy failed. Aborting. >> "C:\ProgramData\GodDrive-Setup.log"
    exit /b 1
)

echo [God Drive] Registering RunOnce key... >> "C:\ProgramData\GodDrive-Setup.log"
reg add "HKLM\Software\Microsoft\Windows\CurrentVersion\RunOnce" /v "GodDriveSetup" /t REG_SZ /d "powershell.exe -ExecutionPolicy Bypass -NoProfile -File C:\ProgramData\GodDrive\Phase3-SilentInstaller.ps1" /f >> "C:\ProgramData\GodDrive-Setup.log"
if errorlevel 1 (
    echo [God Drive] ERROR: Failed to set RunOnce registry key. >> "C:\ProgramData\GodDrive-Setup.log"
    exit /b 1
)

echo [God Drive] Setup staging complete. >> "C:\ProgramData\GodDrive-Setup.log"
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
    }
    else {
        Write-Host "[i] BrowserBackup folder not found. Browser restore will be skipped." -ForegroundColor Yellow
    }

    $addExtra = Read-Host "Do you want to pack extra tools (Git repos / portable apps)? (y/n)"
    if ($addExtra -eq "y") {
        if (-not (Test-Path $ExtraToolsScript)) {
            Write-Warning "Add-ExtraTools.ps1 not found. Skipping extra tools."
        }
        else {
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
    }
    else {
        Write-Host "[i] No ExtraTools folder found. Skipping extra tools payload." -ForegroundColor Yellow
    }

    Write-Section "Step 6 - WinPE Injection"
    $BootWimPath = Join-Path "$UsbDriveLetter\sources" "boot.wim"
    $StagedBootWimPath = Join-Path $bootWimWorkDir "boot.wim"
    if (-not $DryRun) {
        Require-File -Path $BootWimPath
    }

    Invoke-Action -Description "Create temporary WIM mount directory" -Action {
        if (Test-Path $mountDir) {
            Remove-Item -Path $mountDir -Recurse -Force
        }
        New-Item -ItemType Directory -Path $mountDir -Force | Out-Null
    }

    Invoke-Action -Description "Stage boot.wim to a local working directory" -Action {
        if (Test-Path $bootWimWorkDir) {
            Remove-Item -Path $bootWimWorkDir -Recurse -Force
        }
        New-Item -ItemType Directory -Path $bootWimWorkDir -Force | Out-Null
        Copy-Item $BootWimPath $StagedBootWimPath -Force

        $stagedBootWim = Get-Item $StagedBootWimPath -Force
        if ($stagedBootWim.IsReadOnly) {
            $stagedBootWim.IsReadOnly = $false
        }

        attrib.exe -R $StagedBootWimPath | Out-Null
    }

    Invoke-Action -Description "Mount boot.wim index 2" -Action {
        $dismOutput = & dism /Mount-Image /ImageFile:"$StagedBootWimPath" /Index:2 /MountDir:"$mountDir" 2>&1
        if ($LASTEXITCODE -ne 0) {
            $dismText = ($dismOutput | Out-String).Trim()
            if (-not $dismText) {
                $dismText = "No additional DISM output captured."
            }
            throw "DISM mount-image failed with exit code $LASTEXITCODE. Details: $dismText"
        }
    }

    Invoke-Action -Description "Copy sanitizer scripts into WinPE" -Action {
        Copy-Item $SanitizerScript (Join-Path $mountDir "Windows\System32\Sanitize-Disk.cmd") -Force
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
        $dismOutput = & dism /Unmount-Image /MountDir:"$mountDir" /Commit 2>&1
        if ($LASTEXITCODE -ne 0) {
            $dismText = ($dismOutput | Out-String).Trim()
            if (-not $dismText) {
                $dismText = "No additional DISM output captured."
            }
            throw "DISM unmount-image failed with exit code $LASTEXITCODE. Details: $dismText"
        }
    }

    Invoke-Action -Description "Copy modified boot.wim back to target media" -Action {
        Copy-Item $StagedBootWimPath $BootWimPath -Force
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
    Write-Host ("Target type: {0}" -f $selectedTarget.TargetType)
    Write-Host "Target root: $UsbDriveLetter"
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
        }
        catch {
        }
    }

    if (Test-Path $mountDir) {
        try {
            Remove-Item -Path $mountDir -Recurse -Force
        }
        catch {
        }
    }

    if (Test-Path $bootWimWorkDir) {
        try {
            Remove-Item -Path $bootWimWorkDir -Recurse -Force
        }
        catch {
        }
    }

    try {
        Stop-Transcript | Out-Null
    }
    catch {
    }
}
