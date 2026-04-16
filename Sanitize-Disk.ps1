param(
    [int]$Passes = 1
)

Write-Host "=============================================" -ForegroundColor Red
Write-Host "      AUTOMATED DISK SANITIZER WARNING       " -ForegroundColor Red
Write-Host "=============================================" -ForegroundColor Red
Write-Host "This script will wipe all INTERNAL drives."
Write-Host "ALL DATA WILL BE PERMANENTLY DESTROYED."
Write-Host ""
$consent = Read-Host "Type 'YES' (all caps) to confirm and proceed"

if ($consent -cne "YES") {
    Write-Host "Sanitization aborted by user." -ForegroundColor Yellow
    Start-Sleep -Seconds 3
    Exit
}

# Identify internal disks. We filter out USBs to prevent wiping the boot media.
$disksToWipe = Get-Disk | Where-Object { $_.BusType -ne "USB" -and $_.OperationalStatus -eq "Online" }

if (-not $disksToWipe) {
    Write-Host "No fixed internal disks found to sanitize." -ForegroundColor Yellow
    Start-Sleep -Seconds 5
    Exit
}

foreach ($disk in $disksToWipe) {
    Write-Host "`nStarting sanitization for Disk Number: $($disk.Number) ($($disk.FriendlyName))" -ForegroundColor Cyan
    
    try {
        # 1. Clear the partition table
        Write-Host "Clearing partition table..."
        Clear-Disk -Number $disk.Number -RemoveData -Confirm:$false
        
        # 2. Initialize disk to create a partition
        Write-Host "Initializing Disk..."
        Initialize-Disk -Number $disk.Number -PartitionStyle GPT
        
        # 3. Create a temporary volume occupying the full disk
        Write-Host "Creating temporary partition for wiping..."
        $partition = New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter
        $driveLetter = $partition.DriveLetter
        
        # 4. Check for SSD vs HDD and wipe appropriately
        if ($disk.MediaType -match "SSD" -or $disk.MediaType -match "Solid State" -or $disk.MediaType -eq "Unspecified") {
            Write-Host "SSD or Unidentified media detected. Performing full zero-fill..." -ForegroundColor Magenta
            # Full format zero-fills the partition data blocks.
            Format-Volume -DriveLetter $driveLetter -FileSystem NTFS -Full -Confirm:$false | Out-Null
            
            Write-Host "Issuing TRIM command to SSD Controller to flush flash cells..." -ForegroundColor Magenta
            # ReTrim tells the SSD to permanently erase all free (which is now all) cells to combat wear-leveling ghosts
            Optimize-Volume -DriveLetter $driveLetter -ReTrim -Confirm:$false | Out-Null
        } else {
            Write-Host "HDD detected. Performing wiping format with $Passes pass(es)..." -ForegroundColor Magenta
            # For HDD, format /p handles wiping (zero fill followed by n random overwrite passes)
            $argList = "$($driveLetter): /fs:NTFS /p:$Passes /y"
            Start-Process -FilePath "format.exe" -ArgumentList $argList -Wait -NoNewWindow
        }
        
        # 5. Cleanup so the installer has an unallocated disk
        Write-Host "Cleanup: Removing temporary wiping partition..."
        Clear-Disk -Number $disk.Number -RemoveData -Confirm:$false
        
        Write-Host "Disk $($disk.Number) Sanitized Successfully." -ForegroundColor Green
        
    } catch {
        Write-Host "Error sanitizing disk $($disk.Number): $($_.Exception.Message)" -ForegroundColor Red
    }
}

Write-Host "Sanitization process complete." -ForegroundColor Green
Start-Sleep -Seconds 5
