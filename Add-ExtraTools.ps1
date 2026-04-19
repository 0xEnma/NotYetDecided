<#
.SYNOPSIS
    Collects extra tools (Git repos + portable tools) and packs them onto the God Drive.
.DESCRIPTION
    Run automatically by Assemble-UltimateUSB.ps1 during USB assembly.
    - Git repos  : Clones specified repos using MinGit (no system git required on build machine).
                   Downloads a full offline Git installer to deploy on the new machine.
    - Portable   : Accepts a folder or .zip. Auto-zips folders. Packs onto USB.
    During Phase 3, all tools are restored to C:\Dev (repos) and C:\Tools (portables).
#>

param(
    [string]$OutputDir   # Where to put ExtraTools\ folder (the OEM Scripts dir on USB)
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.IO.Compression.FileSystem

if (-not $OutputDir -or -not (Test-Path $OutputDir)) {
    Write-Error "OutputDir not specified or doesn't exist."
    exit 1
}

$ExtraToolsDir = Join-Path $OutputDir "ExtraTools"
$GitReposDir = Join-Path $ExtraToolsDir "GitRepos"
$PortableDir = Join-Path $ExtraToolsDir "PortableTools"
$TempDir = Join-Path $env:TEMP "GodDrive_Tools"

New-Item -ItemType Directory -Path $ExtraToolsDir -Force | Out-Null
New-Item -ItemType Directory -Path $GitReposDir   -Force | Out-Null
New-Item -ItemType Directory -Path $PortableDir   -Force | Out-Null
New-Item -ItemType Directory -Path $TempDir       -Force | Out-Null

# Load existing manifest so we don't lose previously-added entries
$configFile = Join-Path $ExtraToolsDir "tools-config.json"
$Config = @{
    GitRepos      = [System.Collections.Generic.List[hashtable]]::new()
    PortableTools = [System.Collections.Generic.List[hashtable]]::new()
    InstallGit    = $false
}
if (Test-Path $configFile) {
    try {
        $saved = Get-Content $configFile -Raw | ConvertFrom-Json
        foreach ($r in $saved.GitRepos)      { $Config.GitRepos.Add(@{ Name = $r.Name; Url = $r.Url }) }
        foreach ($p in $saved.PortableTools) { $Config.PortableTools.Add(@{ Name = $p.Name; ZipFile = $p.ZipFile }) }
        $Config.InstallGit = [bool]$saved.InstallGit
        Write-Host "[i] Loaded existing manifest: $($Config.GitRepos.Count) repo(s), $($Config.PortableTools.Count) portable tool(s)." -ForegroundColor DarkGray
    } catch {
        Write-Warning "Could not parse existing tools-config.json. Starting fresh."
    }
}

# =========================================================================
# HEADER
# =========================================================================
Write-Host ""
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "       God Drive - Extra Tools Packer        " -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""

# =========================================================================
# SECTION A — GIT REPOSITORIES
# =========================================================================
$addGitRepos = Read-Host "Do you want to add Git repositories to install on the new machine? (y/n)"
if ($addGitRepos -eq "y") {
    $canCloneRepos = $true

    # ---- Ensure Git is available on THIS (build) machine ----
    $GitExe = $null

    if (Get-Command git -ErrorAction SilentlyContinue) {
        $GitExe = "git"
        Write-Host "[+] Git found on this machine." -ForegroundColor Green
    }
    else {
        Write-Host "[-] Git not found on this machine." -ForegroundColor Yellow
        Write-Host "[*] Downloading MinGit portable (no install needed) for cloning..." -ForegroundColor Cyan

        # MinGit = lightweight portable Git for Windows — no installer, no admin rights needed
        $MinGitUrl = "https://github.com/git-for-windows/git/releases/download/v2.47.1.windows.1/MinGit-2.47.1-64-bit.zip"
        $MinGitZip = Join-Path $TempDir "MinGit.zip"
        $MinGitDir = Join-Path $TempDir "MinGit"

        try {
            Write-Host "  Downloading MinGit (~50 MB)..." -ForegroundColor Yellow
            Invoke-WebRequest -Uri $MinGitUrl -OutFile $MinGitZip -UseBasicParsing
            [System.IO.Compression.ZipFile]::ExtractToDirectory($MinGitZip, $MinGitDir)
            $GitExe = Join-Path $MinGitDir "cmd\git.exe"
            Write-Host "[+] MinGit ready at: $GitExe" -ForegroundColor Green
        }
        catch {
            Write-Warning "Failed to download MinGit: $_"
            Write-Warning "Cannot clone Git repositories without Git. Skipping Git repos section."
            $canCloneRepos = $false
        }
    }

    if ($canCloneRepos) {
        # ---- Download full Git offline installer for new machine deployment ----
        $GitInstallerDest = Join-Path $ExtraToolsDir "Git-Installer.exe"
        if (-not (Test-Path $GitInstallerDest)) {
            Write-Host ""
            Write-Host "[*] Downloading full Git installer for the new machine..." -ForegroundColor Cyan
            $GitInstallerUrl = "https://github.com/git-for-windows/git/releases/download/v2.47.1.windows.1/Git-2.47.1-64-bit.exe"

            try {
                Invoke-WebRequest -Uri $GitInstallerUrl -OutFile $GitInstallerDest -UseBasicParsing
                Write-Host "[+] Git installer downloaded ($([math]::Round((Get-Item $GitInstallerDest).Length/1MB,1)) MB)." -ForegroundColor Green
                $Config.InstallGit = $true
            }
            catch {
                Write-Warning "Could not download Git installer: $_"
                Write-Warning "Git will not be automatically installed on the new machine."
            }
        }
        else {
            Write-Host "[+] Git installer already present." -ForegroundColor Green
            $Config.InstallGit = $true
        }

        # ---- Loop: ask for repos ----
        Write-Host ""
        Write-Host "Enter the Git repository URLs to clone (one at a time)." -ForegroundColor Yellow
        Write-Host "Example: https://github.com/username/repo" -ForegroundColor DarkGray
        Write-Host "(Leave blank and press ENTER to stop adding repos)" -ForegroundColor DarkGray
        Write-Host ""

        while ($true) {
            $repoUrl = Read-Host "  Git repo URL"
            if ([string]::IsNullOrWhiteSpace($repoUrl)) { break }

            # Derive repo name from URL
            $repoName = ($repoUrl -split "/")[-1] -replace "\.git$", ""
            $cloneDest = Join-Path $GitReposDir $repoName

            # Check by URL so we don't add duplicate entries to the manifest
            $alreadyListed = $Config.GitRepos | Where-Object { $_.Url -eq $repoUrl }
            if ($alreadyListed) {
                Write-Host "  [i] '$repoName' is already in the manifest. Skipping." -ForegroundColor Yellow
                continue
            }

            if (Test-Path $cloneDest) {
                Write-Host "  [i] '$repoName' already cloned. Adding to manifest." -ForegroundColor Yellow
                $Config.GitRepos.Add(@{ Name = $repoName; Url = $repoUrl })
                continue
            }

            Write-Host "  [*] Cloning '$repoName'..." -ForegroundColor Cyan
            & $GitExe clone $repoUrl $cloneDest 2>&1 | ForEach-Object { Write-Host "      $_" -ForegroundColor DarkGray }

            if ($LASTEXITCODE -eq 0) {
                Write-Host "  [+] Cloned '$repoName' successfully." -ForegroundColor Green
                $Config.GitRepos.Add(@{ Name = $repoName; Url = $repoUrl })
            }
            else {
                Write-Warning "  Failed to clone '$repoUrl'. Check the URL and try again."
            }
        }
    }
}

# =========================================================================
# SECTION B — PORTABLE TOOLS
# =========================================================================
Write-Host ""
$addPortable = Read-Host "Do you want to add portable tools (folders or ZIP files)? (y/n)"

if ($addPortable -eq "y") {
    Write-Host ""
    Write-Host "Portable tools will be restored to C:\Tools\ on the new machine." -ForegroundColor Yellow
    Write-Host "Specify a folder path (will be auto-zipped) or an existing .zip file." -ForegroundColor DarkGray
    Write-Host "(Leave blank and press ENTER to stop adding tools)" -ForegroundColor DarkGray
    Write-Host ""

    while ($true) {
        $toolPath = Read-Host "  Path to folder or .zip"
        if ([string]::IsNullOrWhiteSpace($toolPath)) { break }

        $toolPath = $toolPath.Trim('"')  # strip accidental quotes from drag-and-drop

        if (-not (Test-Path $toolPath)) {
            Write-Warning "  Path not found: $toolPath"
            continue
        }

        $item = Get-Item $toolPath

        if ($item.PSIsContainer) {
            # It's a folder — zip it
            $zipName = "$($item.Name).zip"
            $zipDest = Join-Path $PortableDir $zipName

            Write-Host "  [*] Zipping folder '$($item.Name)'..." -ForegroundColor Cyan
            try {
                [System.IO.Compression.ZipFile]::CreateFromDirectory($item.FullName, $zipDest)
                Write-Host "  [+] Zipped and packed: $zipName ($([math]::Round((Get-Item $zipDest).Length/1MB,1)) MB)" -ForegroundColor Green
                $Config.PortableTools.Add(@{ Name = $item.Name; ZipFile = $zipName })
            }
            catch {
                Write-Warning "  Failed to zip '$($item.Name)': $_"
            }

        }
        elseif ($item.Extension -eq ".zip") {
            # Already a ZIP — just copy it
            $zipDest = Join-Path $PortableDir $item.Name
            Copy-Item $item.FullName $zipDest -Force
            Write-Host "  [+] Copied ZIP: $($item.Name) ($([math]::Round($item.Length/1MB,1)) MB)" -ForegroundColor Green
            $Config.PortableTools.Add(@{ Name = $item.BaseName; ZipFile = $item.Name })

        }
        else {
            Write-Warning "  '$($item.Name)' is not a folder or .zip file. Skipping."
        }
    }
}

# =========================================================================
# SAVE MANIFEST
# =========================================================================
# (configFile already set at top of script)
$Config | ConvertTo-Json -Depth 5 | Out-File $configFile -Encoding utf8
Write-Host ""
Write-Host "[+] Tools manifest saved to tools-config.json" -ForegroundColor Green

# =========================================================================
# SUMMARY
# =========================================================================
Write-Host ""
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "  Extra Tools Packing Complete" -ForegroundColor Green
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "  Git Repos   : $($Config.GitRepos.Count)" -ForegroundColor White
Write-Host "  Portable    : $($Config.PortableTools.Count)" -ForegroundColor White
Write-Host "  Install Git : $($Config.InstallGit)" -ForegroundColor White
Write-Host ""
