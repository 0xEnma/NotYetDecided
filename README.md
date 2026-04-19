# Ultimate God Drive

Windows-only deployment toolkit for building a bootable USB that:

- wipes internal disks from WinPE
- installs Windows 11 unattended
- runs first-boot app installation
- restores browser data
- restores optional extra tools

This project is intentionally Windows-specific for now. It is not designed for Linux, macOS, or multi-OS media.
It can target either a physical USB drive or a mounted VHD/VHDX for VM-based testing.

## Status

The codebase is in a repaired and source-controlled state:

- the main assembler script has been rebuilt
- core scripts parse successfully in PowerShell
- the project has an initial Git commit and remote
- a smoke test is available to validate the repo layout

This is still destructive tooling. Treat it like deployment infrastructure, not a casual utility.

## Main Files

- `Assemble-UltimateUSB.ps1`: main build/orchestration script
- `Sanitize-Disk.ps1`: wipes internal disks from WinPE
- `Run-Wiper.cmd`: launches the sanitizer inside WinPE, then starts Setup
- `Generate-Unattend.ps1`: creates `autounattend.xml`
- `Phase3-SilentInstaller.ps1`: installs selected apps after Windows setup
- `Invoke-SoftwareSelector.ps1`: WPF UI for app selection
- `Export-BrowserData.ps1`: export browser data before wiping a machine
- `Import-BrowserData.ps1`: restore browser data on the fresh install
- `Add-ExtraTools.ps1`: package Git repos and portable tools into the USB payload
- `Smoke-Test.ps1`: smoke test for syntax and required file layout

## Current Workflow

1. Optionally run `Export-BrowserData.ps1` on the machine you plan to wipe.
2. Run `Assemble-UltimateUSB.ps1` as Administrator on a Windows machine.
3. Select apps in the software selector.
4. Select a Windows 11 ISO.
5. Use an existing `autounattend.xml` or generate one.
6. Select the target USB or mounted VHD/VHDX and confirm the destructive operation.
7. Let the assembler:
   - format the USB
   - copy setup files
   - split the install image for FAT32
   - inject WinPE wipe scripts into `boot.wim`
   - inject first-boot scripts into the OEM payload
8. Boot the target machine from the USB, or attach the prepared VHD/VHDX to a VM and boot from it.

## Safety

- This project can destroy data.
- The generated media is designed to wipe internal disks before Windows Setup continues.
- Test in a VM and on sacrificial hardware before trusting it on a real machine.
- Review `Sanitize-Disk.ps1` before use.
- Use `-DryRun` on the assembler when validating flow changes.

## Requirements

- Windows
- PowerShell 5.1+
- Administrator privileges
- Windows tools available on the build machine:
  - `dism`
  - `robocopy`
  - `Mount-DiskImage`
  - storage cmdlets like `Get-Disk`, `Clear-Disk`, `New-Partition`
- A Windows 11 ISO
- A USB drive large enough for the ISO contents and injected payloads

## Quick Start

```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force
.\Smoke-Test.ps1
.\Assemble-UltimateUSB.ps1 -DryRun
.\Assemble-UltimateUSB.ps1
```

## Smoke Test

Run:

```powershell
.\Smoke-Test.ps1
```

The smoke test checks:

- required files exist
- PowerShell scripts parse successfully
- optional payload directories are reported

It does not mount an ISO, modify a USB, or execute destructive operations.

## Notes

- `Project.vhdx` is intentionally ignored by Git.
- browser backup payloads are also ignored to avoid committing personal data
- the repo currently targets Windows only

## Next Up

- stronger preflight validation in the assembler
- better structured logging
- WinPE-side final confirmation before wipe
- VM-based validation of the full deployment path
