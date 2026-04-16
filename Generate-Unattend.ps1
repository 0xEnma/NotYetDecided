<#
.SYNOPSIS
Generates an autounattend.xml file customized for a local Windows 11 installation.
.DESCRIPTION
Run this script on your host machine when preparing the bootable USB. 
It creates a response file that automates Windows 11 partitioning, locale setup, local user creation (bypassing Microsoft Account), and triggers the Phase 3 post-install scripts.
#>

Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "     Windows 11 Unattend Generator Tool      " -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""

$OutputPath = Join-Path -Path $PSScriptRoot -ChildPath "autounattend.xml"

$hasExisting = Test-Path $OutputPath

Write-Host "Please select how you want to handle the Windows Unattend setup:" -ForegroundColor Cyan
if ($hasExisting) {
    Write-Host " 1. Use the EXISTING 'autounattend.xml' file found in this folder."
} else {
    Write-Host " 1. Provide your own 'autounattend.xml' file."
}
Write-Host " 2. Generate a highly customized one online (opens Schneegans generator in your browser)."
Write-Host " 3. Quick-Generate (Uses current System Timezone, sets Computer Name, creates 'Administrator' local admin)."
Write-Host ""
$choice = Read-Host "Enter option (1, 2, or 3) [Default: 3]"

if ([string]::IsNullOrWhiteSpace($choice)) {
    $choice = '3'
}

if ($choice -eq '1') {
    if ($hasExisting) {
        Write-Host "Keeping existing autounattend.xml. Exiting generator." -ForegroundColor Green
        Start-Sleep -Seconds 2
        exit 0
    } else {
        Write-Host "Please place your custom 'autounattend.xml' in this folder." -ForegroundColor Yellow
        Start-Sleep -Seconds 3
        exit 0
    }
}
elseif ($choice -eq '2') {
    Write-Host "Opening Schneegans Windows Unattend Generator in your default browser..." -ForegroundColor Yellow
    Write-Host "Once generated, download the XML and save it exactly as 'autounattend.xml' in this folder."
    Start-Process "https://schneegans.de/windows/unattend-generator/"
    Start-Sleep -Seconds 5
    exit 0
}

# -------------------------------------------------------------------------
# Option 3: Quick-Generate
# -------------------------------------------------------------------------

# Use current Timezone automatically
$Timezone = (Get-TimeZone).Id
Write-Host "Using System Timezone: $Timezone" -ForegroundColor DarkGray

# Fetch Username (automatically set to Administrator as per requirements)
$Username = "Administrator"
Write-Host "Using Local Admin Account: $Username" -ForegroundColor DarkGray

# Fetch Computer Name
$ComputerName = Read-Host "Enter desired Computer Name [Default: Workstation]"
if ([string]::IsNullOrWhiteSpace($ComputerName)) { 
    $ComputerName = "Workstation" 
}

Write-Host "`nGenerating XML file for '$ComputerName'..." -ForegroundColor Yellow

# XML Template with Win11 OOBE bypasses and blank password handling
$xmlContent = @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
    <settings pass="windowsPE">
        <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <SetupUILanguage>
                <UILanguage>en-US</UILanguage>
            </SetupUILanguage>
            <InputLocale>0409:00000409</InputLocale>
            <SystemLocale>en-US</SystemLocale>
            <UILanguage>en-US</UILanguage>
            <UserLocale>en-US</UserLocale>
        </component>
        <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <DiskConfiguration>
                <Disk wcm:action="add">
                    <DiskID>0</DiskID>
                    <WillWipeDisk>true</WillWipeDisk>
                    <CreatePartitions>
                        <CreatePartition wcm:action="add">
                            <Order>1</Order>
                            <Type>EFI</Type>
                            <Size>100</Size>
                        </CreatePartition>
                        <CreatePartition wcm:action="add">
                            <Order>2</Order>
                            <Type>MSR</Type>
                            <Size>16</Size>
                        </CreatePartition>
                        <CreatePartition wcm:action="add">
                            <Order>3</Order>
                            <Type>Primary</Type>
                            <Extend>true</Extend>
                        </CreatePartition>
                    </CreatePartitions>
                    <ModifyPartitions>
                        <ModifyPartition wcm:action="add">
                            <Order>1</Order>
                            <PartitionID>1</PartitionID>
                            <Label>System</Label>
                            <Format>FAT32</Format>
                        </ModifyPartition>
                        <ModifyPartition wcm:action="add">
                            <Order>2</Order>
                            <PartitionID>2</PartitionID>
                        </ModifyPartition>
                        <ModifyPartition wcm:action="add">
                            <Order>3</Order>
                            <PartitionID>3</PartitionID>
                            <Label>Windows</Label>
                            <Format>NTFS</Format>
                            <Letter>C</Letter>
                        </ModifyPartition>
                    </ModifyPartitions>
                </Disk>
            </DiskConfiguration>
            <ImageInstall>
                <OSImage>
                    <InstallTo>
                        <DiskID>0</DiskID>
                        <PartitionID>3</PartitionID>
                    </InstallTo>
                </OSImage>
            </ImageInstall>
            <UserData>
                <AcceptEula>true</AcceptEula>
                <FullName>$Username</FullName>
                <Organization>Local</Organization>
            </UserData>
            <!-- Bypass Win 11 Requirements -->
            <RunSynchronous>
                <RunSynchronousCommand wcm:action="add">
                    <Order>1</Order>
                    <Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassTPMCheck /t REG_DWORD /d 1 /f</Path>
                </RunSynchronousCommand>
                <RunSynchronousCommand wcm:action="add">
                    <Order>2</Order>
                    <Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassSecureBootCheck /t REG_DWORD /d 1 /f</Path>
                </RunSynchronousCommand>
                <RunSynchronousCommand wcm:action="add">
                    <Order>3</Order>
                    <Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassRAMCheck /t REG_DWORD /d 1 /f</Path>
                </RunSynchronousCommand>
            </RunSynchronous>
        </component>
    </settings>
    <settings pass="oobeSystem">
        <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <ComputerName>$ComputerName</ComputerName>
            <TimeZone>$Timezone</TimeZone>
            <OOBE>
                <HideEULAPage>true</HideEULAPage>
                <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
                <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
                <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
                <ProtectYourPC>3</ProtectYourPC>
            </OOBE>
            <UserAccounts>
                <LocalAccounts>
                    <LocalAccount wcm:action="add">
                        <Password>
                            <Value></Value>
                            <PlainText>true</PlainText>
                        </Password>
                        <Description>Local Administrator</Description>
                        <DisplayName>$Username</DisplayName>
                        <Group>Administrators</Group>
                        <Name>$Username</Name>
                    </LocalAccount>
                </LocalAccounts>
            </UserAccounts>
            <AutoLogon>
                <Password>
                    <Value></Value>
                    <PlainText>true</PlainText>
                </Password>
                <Enabled>true</Enabled>
                <LogonCount>1</LogonCount>
                <Username>$Username</Username>
            </AutoLogon>
            <!-- Call Phase 3 SetupComplete -->
            <FirstLogonCommands>
                <SynchronousCommand wcm:action="add">
                    <Order>1</Order>
                    <Path>cmd.exe /c "C:\Windows\Setup\Scripts\SetupComplete.cmd"</Path>
                </SynchronousCommand>
            </FirstLogonCommands>
        </component>
    </settings>
</unattend>
"@

$OutputPath = Join-Path -Path $PSScriptRoot -ChildPath "autounattend.xml"

# Write to file specifying UTF8 encoding without BOM natively
[System.IO.File]::WriteAllText($OutputPath, $xmlContent, (New-Object System.Text.UTF8Encoding($False)))

Write-Host "Success! 'autounattend.xml' has been generated at: $OutputPath" -ForegroundColor Green
Write-Host "Place this file on the root of your Windows installation USB." -ForegroundColor Green
Start-Sleep -Seconds 3
