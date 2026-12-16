<#
.SYNOPSIS
    Checks whether this computer can take the newest version of Windows, says why not and how to solve it, and
    solves after a confirmation what can be solved from Windows.

.DESCRIPTION
    Run alone (one of the Script Manager's tools), it checks the computer and offers the fixes. Force-Online-WU.ps1
    and Force-WSUS-Client.ps1 load it for their target version of Windows, which uses the same checks.

    Checked: the TPM 2.0, UEFI firmware and Secure Boot, the memory, the system disk and its free space, and Windows'
    own compatibility check (which also knows the processor, and the versions Microsoft holds back on a computer).
    Solved here, after a confirmation: a TPM that Windows has not prepared, Windows' check run again, C: extended into
    free space of its disk, the old Windows Update backups deleted, and a legacy BIOS computer's MBR disk converted
    to GPT (Microsoft's MBR2GPT), after which its firmware must be switched to UEFI before it starts again.

.PARAMETER Version
    Run alone: the version to check, e.g. '25H2'. Default: the newest one this script knows that is newer than the computer's.

.PARAMETER Silent
    Asks nothing: the fixes asked with [y/N] are made (TPM prepared, C: extended, old Windows Update backups deleted,
    Windows' check run again); the MBR2GPT conversion, asked with a word to type, is only said.

.NOTES
    Run as Administrator.
#>
# Loaded by the Windows Update scripts, this param block sets $Version and $Silent in their scope: they must not use a
# $Version of their own, and pass their -Silent on when they load it.
[CmdletBinding()]
param(
    [string]$Version,

    [switch]$Silent
)

# Run alone, the messages of the Windows Update scripts.
if (-not (Get-Command Write-Info -ErrorAction SilentlyContinue)) {
    function Write-Stage($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
    function Write-Info($msg) { Write-Host "[*] $msg" -ForegroundColor Gray }
    function Write-Warn($msg) { Write-Host "[!] $msg" -ForegroundColor Yellow }
    function Write-Ok($msg) { Write-Host "[ok] $msg" -ForegroundColor Green }
}

# ----------------- Versions of Windows -----------------
# The versions offered as the target, newest first: add a new one when Microsoft releases it. -TargetVersion
# of the Windows Update scripts can also give another one.
$windowsVersions = [ordered]@{ 'Windows 11' = @('26H2', '25H2'); 'Windows 10' = @('22H2') }
# Where a GPO, or these scripts, keep Windows on a version: TargetReleaseVersion, ProductVersion, TargetReleaseVersionInfo.
$targetPolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$appraiserKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators'
# What the fixes did: the Windows Update scripts don't restart the computer when its firmware must change first.
$UpgradeState = @{ FirmwareChangeNeeded = $false; RestartNeeded = $false }

# This Windows: whether it is a client that gets new versions (not Windows Server, nor an LTSC edition), its product by
# its name (Windows 10, 11, a later one), else by its build (its ProductName says Windows 10 on Windows 11 too), and
# its version (22H2).
function Get-WindowsVersionInfo {
    $current = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $build = [int]$current.CurrentBuild
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $version = if ($current.PSObject.Properties['DisplayVersion'] -and $current.DisplayVersion) { "$($current.DisplayVersion)" } else { "$($current.ReleaseId)" }
    $ltsc = "$($current.EditionID)" -match 'EnterpriseS|LTSC' -or "$($os.Caption)" -match 'LTSC'
    [pscustomobject]@{
        Caption = "$($os.Caption)"
        Client  = [int]$os.ProductType -eq 1 -and -not $ltsc
        Kind    = if ([int]$os.ProductType -ne 1) { 'Windows Server' } elseif ($ltsc) { 'An LTSC edition of Windows' } else { '' }
        Product = if ("$($os.Caption)" -match 'Windows (\d{2})\b') { "Windows $($Matches[1])" } elseif ($build -ge 22000) { 'Windows 11' } else { 'Windows 10' }
        Version = $version.ToUpperInvariant()
        Build   = "$build.$($current.UBR)"
    }
}

function Get-ProductNumber($Product) { return [int]("$Product" -replace '\D', '') }

# Negative when $A is an older Windows than $B: Windows 10 before 11 (and a later one), then by version (21H2 before 22H2).
function Compare-WindowsVersion($A, $B) {
    $first = Get-ProductNumber $A.Product
    $second = Get-ProductNumber $B.Product
    if ($first -ne $second) { return $first.CompareTo($second) }
    return [string]::CompareOrdinal($A.Version, $B.Version)
}

# The newest version this script knows that is newer than the computer's, of its product or a later one.
function Get-NextWindowsVersion($Current) {
    foreach ($product in @($windowsVersions.Keys | Sort-Object { Get-ProductNumber $_ } -Descending)) {
        foreach ($version in $windowsVersions[$product]) {
            $candidate = [pscustomobject]@{ Product = $product; Version = $version }
            if ((Compare-WindowsVersion $Current $candidate) -lt 0) { return $candidate }
        }
    }
    return $null
}

# ----------------- Windows' own check -----------------

# Windows' own result for a version (as PC Health Check and Windows Update use it): ready (Green), ready with
# warnings (Yellow) or not (Red), the hardware it lacks, a hold of Microsoft, and when it checked.
function Get-AppraiserResult([string]$Version) {
    $key = @(Get-ChildItem -Path $appraiserKey -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match "^[A-Z]{2}$Version$" }) | Select-Object -First 1
    if (-not $key) { return [pscustomobject]@{ Found = $false; Result = ''; Hardware = @(); HoldId = ''; HoldReason = ''; Missing = @(); Checked = $null } }
    $values = Get-ItemProperty -Path $key.PSPath
    $none = { param($List) @($List | Where-Object { "$_" -and "$_" -ne 'None' } | ForEach-Object { "$_" }) }
    $checked = $null
    if ("$($values.TimestampEpochString)" -match '^\d+$') { $checked = [DateTimeOffset]::FromUnixTimeSeconds([long]$values.TimestampEpochString).LocalDateTime }
    [pscustomobject]@{
        Found      = $true
        Result     = "$($values.UpgEx)"
        Hardware   = @(& $none $values.RedReason)
        HoldId     = @(& $none $values.GatedBlockId) -join ', '
        HoldReason = @(& $none $values.GatedBlockReason) -join ', '
        Missing    = @(& $none $values.FailedPrereqs)
        Checked    = $checked
    }
}

# What the menu says of a version: ready, not ready and why, or not checked.
function Get-UpgradeReadiness([string]$Version) {
    $check = Get-AppraiserResult $Version
    if (-not $check.Found) { return 'not checked by Windows yet' }
    switch ($check.Result) {
        'Green' { return 'ready' }
        'Yellow' { return 'ready, with warnings' }
        'Red' {
            $reasons = @($check.Hardware) + @($(if ($check.HoldId) { "held back by Microsoft (hold $($check.HoldId))" })) + @($check.Missing | ForEach-Object { "not verified: $_" })
            return "not ready$(if ($reasons) { ': ' + ($reasons -join ', ') })"
        }
    }
    return "not known (Windows says '$($check.Result)')"
}

# What the menu says of a version: the one the computer has, an older one, or whether Windows found it ready for it.
function Get-TargetNote($Current, $Choice) {
    $order = Compare-WindowsVersion $Current $Choice
    if ($order -eq 0) { return 'the version it has' }
    if ($order -gt 0) { return 'older than the version it has: Windows does not go back' }
    if ($Choice.Product -ne 'Windows 10') { return Get-UpgradeReadiness $Choice.Version }
    return ''
}

function Get-LatestCheckTime {
    $times = @(Get-ChildItem -Path $appraiserKey -ErrorAction SilentlyContinue | ForEach-Object { (Get-ItemProperty -Path $_.PSPath).TimestampEpochString } | Where-Object { "$_" -match '^\d+$' } | ForEach-Object { [long]$_ })
    if ($times.Count -eq 0) { return 0 }
    return ($times | Measure-Object -Maximum).Maximum
}

# Has Windows check the computer again (its Compatibility Appraiser task), and waits until it wrote its new result.
function Update-UpgradeCheck {
    $before = Get-LatestCheckTime
    $tasks = @(Get-ScheduledTask -TaskPath '\Microsoft\Windows\Application Experience\' -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -like 'Microsoft Compatibility Appraiser*' })
    if ($tasks.Count -gt 0) { $tasks | Start-ScheduledTask }
    else { Start-Process -FilePath (Join-Path $env:windir 'System32\CompatTelRunner.exe') -ArgumentList '-m:appraiser.dll -f:DoScheduledTelemetryRun' -WindowStyle Hidden }
    Write-Info 'Windows is checking this computer again, for up to 15 minutes...'
    $deadline = (Get-Date).AddMinutes(15)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 20
        if ((Get-LatestCheckTime) -gt $before) {
            Write-Ok 'Windows checked this computer again.'
            return $true
        }
    }
    Write-Warn 'Windows did not finish its check within 15 minutes: run this again later.'
    return $false
}

# ----------------- The computer -----------------

# Physical, or the kind of VM, with its memory, and for Hyper-V the VM's and host's names (from its integration services).
function Get-ComputerPlatform {
    $system = Get-CimInstance -ClassName Win32_ComputerSystem
    $maker = "$($system.Manufacturer)"
    $model = "$($system.Model)"
    $kind = if ($maker -match 'VMware') { 'VMware' }
    elseif ($maker -match 'Microsoft' -and $model -match 'Virtual') { 'Hyper-V' }
    elseif ("$maker $model" -match 'QEMU|KVM|Proxmox|Bochs') { 'KVM' }
    elseif ("$maker $model" -match 'Nutanix|Xen|VirtualBox|innotek|Parallels') { 'VM' }
    else { 'Physical' }
    $guest = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters' -ErrorAction SilentlyContinue
    [pscustomobject]@{
        Kind     = $kind
        Maker    = $maker
        MemoryGB = [math]::Round([double]$system.TotalPhysicalMemory / 1GB, 1)
        VmName   = if ($guest -and $guest.VirtualMachineName) { "$($guest.VirtualMachineName)" } else { '<VM name>' }
        VmHost   = if ($guest -and $guest.PhysicalHostNameFullyQualified) { "$($guest.PhysicalHostNameFullyQualified)" } else { '' }
    }
}

# How this Windows started: SecureBoot (UEFI with Secure Boot on), UEFI (off), BIOS (legacy), or Unknown.
function Get-FirmwareState {
    $ErrorActionPreference = 'Continue'
    try {
        if (Confirm-SecureBootUEFI -ErrorAction Stop) { return 'SecureBoot' }
        return 'UEFI'
    }
    catch [System.PlatformNotSupportedException] {
        return 'BIOS'
    }
    catch {
        $boot = "$(bcdedit.exe /enum '{current}' 2>$null)"
        if ($boot -match 'winload\.efi') { return 'UEFI-unknown' }
        if ($boot -match 'winload\.exe') { return 'BIOS' }
        return 'Unknown'
    }
}

# Present: $null when Windows refused the question (not run as administrator).
function Get-TpmState {
    $failed = $null
    $tpm = Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftTpm' -ClassName Win32_Tpm -ErrorAction SilentlyContinue -ErrorVariable failed
    if (-not $tpm) {
        $denied = @($failed | Where-Object { "$($_.Exception.NativeErrorCode)" -eq 'AccessDenied' }).Count -gt 0
        return [pscustomobject]@{ Present = $(if ($denied) { $null } else { $false }); Version = ''; Ready = $null }
    }
    $ready = $null
    try { $ready = [bool](Get-Tpm -ErrorAction Stop).TpmReady } catch { }
    [pscustomobject]@{ Present = $true; Version = ("$($tpm.SpecVersion)" -split ',')[0].Trim(); Ready = $ready }
}

function Get-SystemDiskState {
    $letter = $env:SystemDrive.TrimEnd(':')
    $partition = Get-Partition -DriveLetter $letter -ErrorAction SilentlyContinue
    $disk = if ($partition) { $partition | Get-Disk -ErrorAction SilentlyContinue } else { $null }
    $volume = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
    $largest = 0
    try { $largest = (Get-PartitionSupportedSize -DriveLetter $letter -ErrorAction Stop).SizeMax } catch { }
    [pscustomobject]@{
        Letter     = $letter
        DiskNumber = if ($disk) { [int]$disk.Number } else { -1 }
        Style      = if ($disk) { "$($disk.PartitionStyle)" } else { '' }
        DiskGB     = if ($disk) { [math]::Round($disk.Size / 1GB) } else { 0 }
        FreeGB     = if ($volume) { [math]::Round($volume.SizeRemaining / 1GB, 1) } else { 0 }
        GrowGB     = if ($partition -and $largest -gt $partition.Size + 1GB) { [math]::Round(($largest - $partition.Size) / 1GB) } else { 0 }
    }
}

# The Windows Update backups that Force-Online-WU.ps1 and Force-WSUS-Client.ps1 leave, older than a day.
function Get-OldUpdateBackups {
    @(foreach ($place in @(@($env:windir, 'SoftwareDistribution'), @((Join-Path $env:windir 'System32'), 'catroot2'))) {
            Get-ChildItem -LiteralPath $place[0] -Directory -Force -Filter "$($place[1]).bak_*" -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^\w+\.bak_\d{8}_\d{6}$' -and $_.LastWriteTime -lt (Get-Date).AddDays(-1) }
        })
}

# ----------------- The fixes this script can make -----------------

function Initialize-UpgradeTpm {
    $result = Initialize-Tpm -AllowClear:$false -AllowPhysicalPresence -ErrorAction Stop
    if ($result.RestartRequired -or $result.ShutdownRequired) {
        $UpgradeState.RestartNeeded = $true
        Write-Warn 'The TPM is ready after a restart; the computer may ask at start to confirm it.'
    }
    else {
        Write-Ok 'The TPM is ready.'
    }
}

function Expand-SystemPartition {
    $letter = $env:SystemDrive.TrimEnd(':')
    $largest = (Get-PartitionSupportedSize -DriveLetter $letter -ErrorAction Stop).SizeMax
    Resize-Partition -DriveLetter $letter -Size $largest -ErrorAction Stop
    Write-Ok "$($env:SystemDrive) extended to $([math]::Round($largest / 1GB)) GB."
}

function Remove-OldUpdateBackups {
    $clean = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'Clean-WU-Backup.ps1' } else { '' }
    if ($clean -and (Test-Path -LiteralPath $clean)) {
        # -Silent: its own log does not open in Notepad in the middle of this run.
        & $clean -OlderThanDays 1 -Force -Silent
        return
    }
    foreach ($folder in Get-OldUpdateBackups) {
        & $env:ComSpec /d /c "rd /s /q `"\\?\$($folder.FullName)`" 2>nul"
        Write-Info "Deleted $($folder.FullName)"
    }
}

# Microsoft's MBR2GPT: checks the disk first, suspends BitLocker, then converts it. The computer must then not start
# again before its firmware is UEFI, so the Windows Update scripts no longer restart it.
function Convert-SystemDiskToGpt([int]$DiskNumber) {
    $ErrorActionPreference = 'Continue'
    $tool = Join-Path $env:windir 'System32\MBR2GPT.exe'
    if (-not (Test-Path -LiteralPath $tool)) { throw 'MBR2GPT.exe is not on this Windows: it comes with Windows 10 1703 and later.' }
    Write-Info "Checking that disk $DiskNumber can be converted (MBR2GPT /validate)"
    & $tool /validate "/disk:$DiskNumber" /allowFullOS | ForEach-Object { Write-Info "  $_" }
    if ($LASTEXITCODE -ne 0) { throw "MBR2GPT says disk $DiskNumber can't be converted (code $LASTEXITCODE): see $env:windir\setupact.log." }
    $bitLocker = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction SilentlyContinue
    if ($bitLocker -and "$($bitLocker.ProtectionStatus)" -eq 'On') {
        Suspend-BitLocker -MountPoint $env:SystemDrive -RebootCount 2 | Out-Null
        Write-Info 'BitLocker suspended for the next 2 restarts.'
    }
    & $tool /convert "/disk:$DiskNumber" /allowFullOS | ForEach-Object { Write-Info "  $_" }
    if ($LASTEXITCODE -ne 0) { throw "MBR2GPT could not convert disk $DiskNumber (code $LASTEXITCODE): see $env:windir\setupact.log." }
    $UpgradeState.FirmwareChangeNeeded = $true
    Write-Warn 'The disk is GPT now. Before the computer starts again, switch its firmware to UEFI, or it will not start. This script does not restart it.'
}

# ----------------- What is missing, why, and the solution -----------------

# How to give the computer a TPM 2.0 or Secure Boot, for its platform.
function Get-PlatformSolution([string]$What, $Platform) {
    $hyperV = "On the Hyper-V host$(if ($Platform.VmHost) { " ($($Platform.VmHost))" }), with the VM off"
    switch ("$What/$($Platform.Kind)") {
        'TPM/VMware' { return 'Shut the VM down, then Edit Settings > Add New Device > Trusted Platform Module. The VM needs EFI firmware, and vCenter a key provider (Configure > Key Providers, e.g. a Native Key Provider: keep its backup).' }
        'TPM/Hyper-V' { return "$hyperV`: Set-VMKeyProtector -VMName '$($Platform.VmName)' -NewLocalKeyProtector; Enable-VMTPM -VMName '$($Platform.VmName)'. On a cluster, the other nodes need the VM's guardian certificates too." }
        'TPM/KVM' { return 'With the VM off, add a TPM 2.0 to it (Proxmox: Hardware > Add > TPM State, version 2.0).' }
        'TPM/VM' { return 'With the VM off, add a virtual TPM 2.0 to it in the hypervisor.' }
        'TPM/Physical' { return "Turn the TPM on in the firmware setup (called Intel PTT, AMD fTPM or Security Chip), then start Windows. A computer that has none needs a TPM module, or another computer." }
        'SecureBoot/VMware' { return 'Shut the VM down, then Edit Settings > VM Options > Boot Options > Secure Boot: on (with EFI firmware).' }
        'SecureBoot/Hyper-V' { return "$hyperV`: Set-VMFirmware -VMName '$($Platform.VmName)' -EnableSecureBoot On -SecureBootTemplate MicrosoftWindows" }
        'SecureBoot/KVM' { return 'With the VM off, give it OVMF (UEFI) firmware with Secure Boot keys (Proxmox: an EFI disk with pre-enrolled keys).' }
        'SecureBoot/VM' { return 'With the VM off, turn Secure Boot on in its firmware settings in the hypervisor.' }
        'SecureBoot/Physical' { return 'In the firmware setup, turn Secure Boot on, with the standard (Microsoft) keys.' }
    }
}

# What keeps the computer from a version: each with what was found, why it matters, the solution, and the fix this
# script can make (Auto, with its text, and the answer it asks for: y, or a word to type).
function Get-UpgradeProblems([string]$Version) {
    $problems = New-Object System.Collections.Generic.List[object]
    $add = {
        param($Name, $Found, $Why, $Solution, $AutoText = '', $Auto = $null, $Confirm = 'y', $Data = $null)
        $problems.Add([pscustomobject]@{ Name = $Name; Found = $Found; Why = $Why; Solution = $Solution; AutoText = $AutoText; Auto = $Auto; Confirm = $Confirm; Data = $Data })
    }
    $platform = Get-ComputerPlatform
    $firmware = Get-FirmwareState
    $tpm = Get-TpmState
    $disk = Get-SystemDiskState
    $check = Get-AppraiserResult $Version
    $vm = $platform.Kind -ne 'Physical'

    if ($firmware -eq 'BIOS') {
        $why = 'Windows 11 needs UEFI firmware with Secure Boot, which starts Windows from a GPT disk.'
        $firmwareStep = switch ($platform.Kind) {
            'VMware' { 'shut the VM down, then Edit Settings > VM Options > Boot Options > Firmware: EFI' }
            'Physical' { 'set the boot mode to UEFI in the firmware setup (CSM or Legacy off)' }
            default { 'switch the VM to UEFI (OVMF) firmware in the hypervisor, with the VM off' }
        }
        if ($platform.Kind -eq 'Hyper-V') {
            & $add 'UEFI firmware' 'this VM is a generation 1 VM, which starts in legacy BIOS mode' $why 'A generation 1 VM cannot become generation 2: Windows 11 needs a new generation 2 VM. Not solvable on this VM.'
        }
        elseif ($disk.Style -eq 'MBR') {
            & $add 'UEFI firmware' "this computer starts in legacy BIOS mode, from an MBR disk (disk $($disk.DiskNumber))" $why `
                "1. Convert the system disk to GPT with Microsoft's MBR2GPT (this script can). 2. Before the computer starts again, $firmwareStep. 3. Turn Secure Boot on." `
                "convert disk $($disk.DiskNumber) to GPT with MBR2GPT (checked first, BitLocker suspended); the computer must then not start again before its firmware is UEFI" `
                { param($Problem) Convert-SystemDiskToGpt -DiskNumber $Problem.Data } 'CONVERT' $disk.DiskNumber
        }
        else {
            & $add 'UEFI firmware' 'this computer starts in legacy BIOS mode' $why "$($firmwareStep.Substring(0, 1).ToUpperInvariant())$($firmwareStep.Substring(1)), then turn Secure Boot on."
        }
    }
    elseif ($firmware -eq 'UEFI') {
        & $add 'Secure Boot' 'off' 'Windows 11 needs Secure Boot, which only lets Windows start with a trusted boot loader.' (Get-PlatformSolution 'SecureBoot' $platform)
    }
    elseif ($firmware -in 'Unknown', 'UEFI-unknown') {
        & $add 'Secure Boot' 'could not be checked' 'Windows 11 needs UEFI firmware with Secure Boot.' 'Run this as administrator to check it.'
    }

    if ($null -eq $tpm.Present) {
        & $add 'TPM 2.0' 'could not be checked' 'Windows 11 needs a TPM 2.0.' 'Run this as administrator to check it.'
    }
    elseif (-not $tpm.Present) {
        & $add 'TPM 2.0' 'none found' 'Windows 11 needs a TPM 2.0 security chip, physical or virtual.' (Get-PlatformSolution 'TPM' $platform)
    }
    elseif ($tpm.Version -notmatch '^2') {
        & $add 'TPM 2.0' "a TPM $($tpm.Version)" 'Windows 11 needs a TPM 2.0.' $(if ($vm) { 'Give the VM a virtual TPM 2.0 instead: ' + (Get-PlatformSolution 'TPM' $platform) } else { 'Some computers switch their TPM to 2.0 with a firmware update or a tool of their manufacturer (Dell, HP, Lenovo); otherwise this computer cannot take Windows 11.' })
    }
    elseif ($tpm.Ready -eq $false) {
        & $add 'TPM 2.0' 'present, but not prepared by Windows' 'Windows 11 uses the TPM once Windows has prepared it.' 'Prepare it (this script can); it may need a restart, and a confirmation at start.' 'prepare the TPM (Initialize-Tpm, nothing is erased)' { Initialize-UpgradeTpm }
    }

    if ($platform.MemoryGB -gt 0 -and $platform.MemoryGB -lt 3.8) {
        & $add 'Memory' "$($platform.MemoryGB) GB" 'Windows 11 needs 4 GB of memory.' $(if ($vm) { 'Give the VM at least 4 GB of memory, with the VM off.' } else { 'Add memory to this computer.' })
    }

    $grow = if ($disk.GrowGB -gt 0) { "extend $($env:SystemDrive) into the $($disk.GrowGB) GB free on its disk" } else { '' }
    if ($disk.DiskGB -gt 0 -and $disk.DiskGB -lt 64) {
        & $add 'System disk' "$($disk.DiskGB) GB" 'Windows 11 needs a disk of 64 GB.' `
            $(if ($vm) { "Make the VM's disk at least 64 GB in the hypervisor, then extend $($env:SystemDrive) (this script can, once the disk is larger)." } else { 'Put a larger disk in this computer.' }) `
            $grow $(if ($grow) { { Expand-SystemPartition } } else { $null })
    }
    elseif ($disk.FreeGB -gt 0 -and $disk.FreeGB -lt 20) {
        $backups = @(Get-OldUpdateBackups)
        $solution = if ($grow) { "Extend $($env:SystemDrive) into the free space of its disk (this script can)." }
        elseif ($backups.Count -gt 0) { "Delete the $($backups.Count) old Windows Update backups (this script can), then empty the Recycle Bin and run Disk Cleanup (cleanmgr) for system files." }
        elseif ($vm) { "Make the VM's disk larger in the hypervisor, then extend $($env:SystemDrive); or run Disk Cleanup (cleanmgr) for system files." }
        else { 'Run Disk Cleanup (cleanmgr) for system files, empty the Recycle Bin, and move or delete large files.' }
        $fixText = if ($grow) { $grow } elseif ($backups.Count -gt 0) { "delete the $($backups.Count) Windows Update backups older than a day" } else { '' }
        $fix = if ($grow) { { Expand-SystemPartition } } elseif ($backups.Count -gt 0) { { Remove-OldUpdateBackups } } else { $null }
        & $add "Free space on $($env:SystemDrive)" "$($disk.FreeGB) GB" 'Installing a new version of Windows needs about 20 GB free.' $solution $fixText $fix
    }

    # What only Windows' own check knows: the processor, a hold of Microsoft, and what it could not verify. What it
    # says of the TPM, Secure Boot, memory or disk that this script found fine is older than a fix.
    if ($check.Found -and $check.Result -eq 'Red') {
        $covered = 'tpm|secure|uefi|memory|ram|storage|disk|drive'
        foreach ($code in $check.Hardware) {
            if ($code -match 'cpu|processor|sse|popcnt|fms') {
                & $add 'Processor' "not supported by this version (Windows: $code)" 'Windows 11 runs only on processors Microsoft supports.' $(if ($vm) { "The host's processor counts: this version needs a host with a supported processor." } else { 'Not solvable on this computer. Microsoft lets an upgrade from the ISO go on with the registry value AllowUpgradesWithUnsupportedTPMOrCPU, without support and without the guarantee of updates.' })
            }
            elseif ($code -notmatch $covered) {
                & $add "Windows' check" "says $code" 'It keeps this computer from this version.' "Look up '$code' with 'Windows 11 upgrade' in Microsoft's documentation."
            }
            elseif (-not @($problems | Where-Object { $_.Name -match 'TPM|Secure|UEFI|Memory|disk|space' })) {
                & $add "Windows' check" "still says $code, which is fine now" "Its last check$(if ($check.Checked) { " ($($check.Checked.ToString('dd/MM/yyyy HH:mm')))" }) is older than the fix." 'Have Windows check again (asked below).'
            }
        }
        if ($check.HoldId) {
            & $add 'Hold of Microsoft' "hold $($check.HoldId)$(if ($check.HoldReason) { ": $($check.HoldReason)" })" "Microsoft holds this version back on this computer because of a known problem with one of its drivers or applications." "Update that driver or application (the hold names it), or wait until Microsoft lifts the hold, or choose another version. Windows' release health page lists the known problems."
        }
        foreach ($item in $check.Missing) {
            & $add "Windows' check" "could not verify $item" 'Windows does not offer a version it could not check the computer for.' 'Have Windows check again (asked below); if it stays, look up the item in Microsoft documentation.'
        }
    }
    return , $problems
}

# Says why a version is not ready, with the solution, and makes the fixes this script can, after a confirmation.
# -NoQuestions (a target version given): only says it. Then offers to have Windows check again. -Silent: makes the
# fixes asked with [y/N] and has Windows check again without a question, and only says the ones asked with a word.
function Invoke-UpgradeDoctor([string]$Version, [string]$Product, [switch]$NoQuestions, [switch]$Silent) {
    $problems = Get-UpgradeProblems $Version
    $check = Get-AppraiserResult $Version
    Write-Host ''
    if ($problems.Count -eq 0) {
        Write-Info "Nothing found missing for $Product $Version$(if ($check.Found -and $check.Result -eq 'Red') { ", though Windows' last check says not ready" })."
    }
    else {
        Write-Host "Why $Product $Version is not ready on this computer:" -ForegroundColor Cyan
    }
    $changed = $false
    foreach ($problem in $problems) {
        Write-Warn "$($problem.Name): $($problem.Found)"
        Write-Host "    Why: $($problem.Why)"
        Write-Host "    Solution: $($problem.Solution)"
        if (-not $problem.Auto) { continue }
        if ($Silent -and $problem.Confirm -eq 'y') {
            Write-Host "    Done without a question (-Silent): $($problem.AutoText)."
            $go = $true
        }
        elseif ($Silent) {
            Write-Host "    This script can $($problem.AutoText), but not silently: run it without -Silent and type $($problem.Confirm)."
            continue
        }
        elseif ($NoQuestions) {
            Write-Host "    This script can $($problem.AutoText): run it without -TargetVersion to be asked."
            continue
        }
        else {
            $prompt = if ($problem.Confirm -eq 'y') { "    Do it now: $($problem.AutoText)? [y/N]" } else { "    Type $($problem.Confirm) to $($problem.AutoText) (Enter: no)" }
            $answer = "$(Read-Host -Prompt $prompt)".Trim()
            $go = if ($problem.Confirm -eq 'y') { $answer -match '^(y|yes|o|oui)$' } else { $answer -ceq $problem.Confirm }
        }
        if (-not $go) {
            Write-Info 'Not done.'
            continue
        }
        try {
            # On screen only: what a fix writes must not become the target version the scripts get back.
            & $problem.Auto $problem | Out-Host
            $changed = $true
        }
        catch {
            Write-Warn "It could not be done: $($_.Exception.Message)"
        }
    }
    if ($UpgradeState.FirmwareChangeNeeded -or $UpgradeState.RestartNeeded) {
        Write-Warn "$(if ($UpgradeState.FirmwareChangeNeeded) { 'Switch the firmware to UEFI and turn Secure Boot on' } else { 'Restart the computer' }), then run this again: Windows checks the computer again within a day."
        return
    }
    $old = $check.Found -and $check.Checked -and $check.Checked -lt (Get-Date).AddDays(-7)
    $stale = @($problems | Where-Object { $_.Found -match 'fine now|could not verify' }).Count -gt 0
    $unexplained = $check.Result -eq 'Red' -and $problems.Count -eq 0
    if (($NoQuestions -and -not $Silent) -or -not ($changed -or $old -or $stale -or $unexplained -or -not $check.Found)) { return }
    $when = if ($check.Checked) { "on $($check.Checked.ToString('dd/MM/yyyy HH:mm'))" } else { 'never' }
    if ($Silent) {
        Write-Info "Windows last checked this computer $when`: checked again without a question (-Silent)."
        [void](Update-UpgradeCheck)
        return
    }
    $answer = "$(Read-Host -Prompt "Windows last checked this computer $when. Check it again now (up to 15 minutes)? [y/N]")".Trim()
    if ($answer -match '^(y|yes|o|oui)$') { [void](Update-UpgradeCheck) }
}

# ----------------- The target version -----------------

# The check in the Windows Update scripts: when it fails, the updates go on.
function Invoke-SafeUpgradeDoctor([string]$Version, [string]$Product, [switch]$NoQuestions, [switch]$Silent) {
    try { Invoke-UpgradeDoctor -Version $Version -Product $Product -NoQuestions:$NoQuestions -Silent:$Silent }
    catch { Write-Warn "What keeps this computer from $Product $Version could not be checked: $($_.Exception.Message)" }
}

# The target version: -TargetVersion, else asked, with the newest version the computer can take proposed (-Silent:
# taken without a question). Before the question, why the newest version is not ready, when it is not. $null: leave
# the version and the policy as they are.
function Read-WindowsTarget($Current, [string]$Given, [switch]$Silent) {
    if (-not $Current.Client) {
        Write-Info "$($Current.Kind) gets no new version through Windows Update: the target version is left as it is."
        return $null
    }
    $policy = Get-ItemProperty -Path $targetPolicyKey -ErrorAction SilentlyContinue
    if ($policy -and $policy.TargetReleaseVersion -eq 1 -and $policy.TargetReleaseVersionInfo) {
        Write-Warn "A policy keeps this computer on $(if ($policy.ProductVersion) { $policy.ProductVersion } else { $Current.Product }) $($policy.TargetReleaseVersionInfo)."
    }
    if ($policy -and $policy.DisableOSUpgrade -eq 1) {
        Write-Warn "A policy turns off the upgrade to a new version of Windows (DisableOSUpgrade)."
    }

    if ($Given) {
        if ($Given -match '^\s*keep\s*$') { return $null }
        if ($Given -notmatch '^\s*(?:(?<product>Windows \d{2})\s+)?(?<version>\d{2}H[12])\s*$') {
            throw "-TargetVersion is a version such as 'Windows 11 25H2', '25H2' or 'keep', not '$Given'."
        }
        $product = if ($Matches['product']) { 'Windows ' + ($Matches['product'] -replace '\D', '') }
        elseif ($Current.Product -eq 'Windows 10' -and $Matches['version'] -le '22H2') { 'Windows 10' }
        elseif ((Get-ProductNumber $Current.Product) -gt 11) { $Current.Product }
        else { 'Windows 11' }
        $target = [pscustomobject]@{ Product = $product; Version = $Matches['version'].ToUpperInvariant(); Note = '' }
        $target.Note = Get-TargetNote $Current $target
        if ($target.Note -match '^not ready') { Invoke-SafeUpgradeDoctor -Version $target.Version -Product $target.Product -NoQuestions -Silent:$Silent }
        return $target
    }

    # The newest version not ready: why, the solution, and the fixes this script can make.
    $next = Get-NextWindowsVersion $Current
    if ($next -and $next.Product -ne 'Windows 10' -and (Get-UpgradeReadiness $next.Version) -notmatch '^ready') {
        Invoke-SafeUpgradeDoctor -Version $next.Version -Product $next.Product -Silent:$Silent
    }

    # The versions of its product and the later ones (Windows 10 22H2 and Windows 11 on Windows 10). Proposed: the first
    # newer one the computer can take, a later product only when Windows' own check found the computer ready for it.
    $choices = New-Object System.Collections.Generic.List[object]
    foreach ($product in $windowsVersions.Keys) {
        if ((Get-ProductNumber $product) -lt (Get-ProductNumber $Current.Product)) { continue }
        foreach ($version in $windowsVersions[$product]) {
            $choice = [pscustomobject]@{ Product = $product; Version = $version; Note = '' }
            $choice.Note = Get-TargetNote $Current $choice
            $choices.Add($choice)
        }
    }
    if ($choices.Count -eq 0) {
        Write-Info "This script knows no version of $($Current.Product) yet: add them to `$windowsVersions at the start of Test-UpgradeReadiness.ps1. The target version is left as it is."
        return $null
    }
    $proposed = @($choices | Where-Object { (Compare-WindowsVersion $Current $_) -lt 0 -and $_.Note -notmatch '^not ready' -and ($_.Product -eq $Current.Product -or $_.Note -match '^ready') }) | Select-Object -First 1
    if (-not $proposed) {
        $proposed = @($choices | Where-Object { (Compare-WindowsVersion $Current $_) -eq 0 }) | Select-Object -First 1
    }

    Write-Host ''
    Write-Host 'Target version of Windows for this computer:' -ForegroundColor Cyan
    for ($n = 0; $n -lt $choices.Count; $n++) {
        $choice = $choices[$n]
        Write-Host ("  {0}. {1} {2}{3}{4}" -f ($n + 1), $choice.Product, $choice.Version, $(if ($choice.Note) { " - $($choice.Note)" }), $(if ([object]::ReferenceEquals($choice, $proposed)) { '  (proposed)' }))
    }
    Write-Host '  K. Keep the version and the policy as they are'
    if ($Silent) {
        if ($proposed) {
            Write-Info "Taken without a question (-Silent): $($proposed.Product) $($proposed.Version), the one proposed."
            return $proposed
        }
        Write-Info 'Kept without a question (-Silent): the version and the policy stay as they are.'
        return $null
    }
    $default = if ($proposed) { [string]($choices.IndexOf($proposed) + 1) } else { 'K' }
    while ($true) {
        $answer = "$(Read-Host -Prompt "Number or K (Enter: $default)")".Trim()
        if (-not $answer) { $answer = $default }
        if ($answer -match '^[Kk]$') { return $null }
        $number = 0
        if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -le $choices.Count) { return $choices[$number - 1] }
        Write-Warn "Type a number from 1 to $($choices.Count), or K."
    }
}

# Writes the target version where Windows Update reads it, so it offers that version and none other.
function Set-WindowsTarget($Target) {
    if ($Target.Note -match '^older') {
        Write-Warn "$($Target.Product) $($Target.Version) is older than the version this computer has: it stays on its version, and gets no newer one."
    }
    if ($Target.Note -match '^not ready') {
        Write-Warn "Windows found this computer $($Target.Note): Windows Update will probably not offer $($Target.Product) $($Target.Version)."
    }
    if (-not (Test-Path $targetPolicyKey)) { New-Item -Path $targetPolicyKey -Force | Out-Null }
    New-ItemProperty -Path $targetPolicyKey -Name TargetReleaseVersion -PropertyType DWord -Value 1 -Force | Out-Null
    New-ItemProperty -Path $targetPolicyKey -Name ProductVersion -PropertyType String -Value $Target.Product -Force | Out-Null
    New-ItemProperty -Path $targetPolicyKey -Name TargetReleaseVersionInfo -PropertyType String -Value $Target.Version -Force | Out-Null
    $policy = Get-ItemProperty -Path $targetPolicyKey
    if ($policy.DisableOSUpgrade -eq 1) {
        New-ItemProperty -Path $targetPolicyKey -Name DisableOSUpgrade -PropertyType DWord -Value 0 -Force | Out-Null
        Write-Info "Upgrade to a new version of Windows turned on again (DisableOSUpgrade = 0)."
    }
    if ($policy.DeferFeatureUpdates -eq 1 -and $policy.DeferFeatureUpdatesPeriodInDays -gt 0) {
        Write-Warn "A policy defers new versions of Windows by $($policy.DeferFeatureUpdatesPeriodInDays) days: Windows Update may not offer $($Target.Product) $($Target.Version) yet."
    }
    Write-Ok "Target version set: $($Target.Product) $($Target.Version)."
    if ((Get-CimInstance -ClassName Win32_ComputerSystem).PartOfDomain) {
        Write-Warn "This computer is in a domain: a GPO that sets the target version puts its own back at its next refresh. Change it in the GPO too; an upgrade already started goes on."
    }
}

function New-UpdateCollection { New-Object -ComObject Microsoft.Update.UpdateColl }

# ----------------- Progress of a search, download or installation -----------------

# Windows Update calls these back from its own threads while it works. They do nothing (no PowerShell runs on those
# threads): the progress is read from the job it returns.
function Get-UpdateCallback {
    if (-not ('MoseWindowsUpdate.Callback' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @"
using System.Runtime.InteropServices;
namespace MoseWindowsUpdate {
    [ComImport, Guid("88AEE058-D4B0-4725-A2F1-814A67AE964C"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface ISearchCompletedCallback { void Invoke([MarshalAs(UnmanagedType.IUnknown)] object job, [MarshalAs(UnmanagedType.IUnknown)] object args); }
    [ComImport, Guid("8C3F1CDD-6173-4591-AEBD-A56A53CA77C1"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IDownloadProgressChangedCallback { void Invoke([MarshalAs(UnmanagedType.IUnknown)] object job, [MarshalAs(UnmanagedType.IUnknown)] object args); }
    [ComImport, Guid("77254866-9F5B-4C8E-B9E2-C77A8530D64B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IDownloadCompletedCallback { void Invoke([MarshalAs(UnmanagedType.IUnknown)] object job, [MarshalAs(UnmanagedType.IUnknown)] object args); }
    [ComImport, Guid("E01402D5-F8DA-43BA-A012-38894BD048F1"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IInstallationProgressChangedCallback { void Invoke([MarshalAs(UnmanagedType.IUnknown)] object job, [MarshalAs(UnmanagedType.IUnknown)] object args); }
    [ComImport, Guid("45F4F6F3-D602-4F98-9A8A-3EFA152AD2D3"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IInstallationCompletedCallback { void Invoke([MarshalAs(UnmanagedType.IUnknown)] object job, [MarshalAs(UnmanagedType.IUnknown)] object args); }
    [ComVisible(true), ClassInterface(ClassInterfaceType.None)]
    public sealed class Callback : ISearchCompletedCallback, IDownloadProgressChangedCallback, IDownloadCompletedCallback, IInstallationProgressChangedCallback, IInstallationCompletedCallback {
        void ISearchCompletedCallback.Invoke(object job, object args) { }
        void IDownloadProgressChangedCallback.Invoke(object job, object args) { }
        void IDownloadCompletedCallback.Invoke(object job, object args) { }
        void IInstallationProgressChangedCallback.Invoke(object job, object args) { }
        void IInstallationCompletedCallback.Invoke(object job, object args) { }
    }
}
"@
    }
    return New-Object MoseWindowsUpdate.Callback
}

function Format-UpgradeSize($Bytes) {
    $value = [double]$Bytes
    if ($value -ge 1GB) { return '{0:N1} GB' -f ($value / 1GB) }
    return '{0:N0} MB' -f ($value / 1MB)
}

# What Windows Update has really received, by file, from Delivery Optimization, which downloads for it: what arrives
# while its own percentage does not move (a new version of Windows can stay at 0% a long time). $null without it.
function Get-DownloadBytes {
    try {
        $files = @{}
        # Without a job, it warns "No active Delivery Optimization download or upload jobs" each time: not shown.
        foreach ($item in @(Get-DeliveryOptimizationStatus -ErrorAction Stop -WarningAction SilentlyContinue)) {
            if ("$($item.PredefinedCallerApplication)" -and "$($item.PredefinedCallerApplication)" -notmatch '^WU') { continue }
            $files["$($item.FileId)"] = [double]$item.TotalBytesDownloaded
        }
        return $files
    }
    catch {
        return $null
    }
}

# What the network adapters received: Windows Update downloads with BITS instead when Delivery Optimization is off.
function Get-NetworkBytes {
    try { return [double](@(Get-NetAdapterStatistics -ErrorAction Stop) | Measure-Object -Property ReceivedBytes -Sum).Sum }
    catch { return $null }
}

# Whether this computer opens a TCP connection to a server, within 3 seconds.
function Test-TcpPort([string]$HostName, [int]$Port) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $wait = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $wait.AsyncWaitHandle.WaitOne(3000)) { return $false }
        $client.EndConnect($wait)
        return $true
    }
    catch { return $false }
    finally { $client.Close() }
}

# The proxy of Windows Update: WinHTTP's (netsh winhttp show proxy), not the browser's. Empty when it goes direct.
function Get-UpdateProxy {
    try {
        $settings = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Connections' -Name WinHttpSettings -ErrorAction Stop).WinHttpSettings
        # Flags at 8 (1: direct, 2: a proxy), then the length of the proxy at 12 and the proxy itself.
        if ($settings.Length -lt 16 -or ([BitConverter]::ToInt32($settings, 8) -band 2) -eq 0) { return '' }
        $length = [BitConverter]::ToInt32($settings, 12)
        if ($length -le 0 -or 16 + $length -gt $settings.Length) { return '' }
        return [Text.Encoding]::ASCII.GetString($settings, 16, $length)
    }
    catch { return '' }
}

# Why Windows Update may download nothing: on battery (it does not download a new version of Windows then), or a
# metered connection. -Network, when nothing came: a service it downloads with turned off, its proxy, or the servers
# it downloads from not reachable (a firewall that lets the search through over HTTPS can still stop the downloads,
# which also use HTTP, port 80, and other servers): Microsoft's, or the WSUS server this computer is set to.
function Get-DownloadBlockers([switch]$Network) {
    $blockers = @()
    if ($Network) {
        foreach ($name in 'wuauserv', 'BITS', 'DoSvc') {
            $service = Get-Service -Name $name -ErrorAction SilentlyContinue
            if ($service -and "$($service.StartType)" -eq 'Disabled') {
                $blockers += "the service $($service.DisplayName) ($name) is disabled, and Windows Update downloads with it"
            }
        }
        $proxy = Get-UpdateProxy
        if ($proxy) {
            $blockers += "Windows Update goes through the WinHTTP proxy $proxy (netsh winhttp show proxy): check that it lets its downloads through, or set -ResetProxy `$true when this computer reaches the Internet without it"
        }
        else {
            $targets = @('dl.delivery.mp.microsoft.com:80', 'download.windowsupdate.com:80', 'dl.delivery.mp.microsoft.com:443')
            $wsus = ''
            try {
                $policy = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction Stop
                $au = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -ErrorAction Stop
                if ([int]$au.UseWUServer -eq 1 -and "$($policy.WUServer)") {
                    $uri = [Uri]"$($policy.WUServer)"
                    $wsus = $uri.Host
                    $targets = @("$($uri.Host):$($uri.Port)")
                }
            }
            catch { }
            $closed = @(foreach ($target in $targets) {
                    $parts = $target -split ':'
                    if (-not (Test-TcpPort $parts[0] ([int]$parts[1]))) { $target }
                })
            if ($closed.Count -gt 0) {
                $where = if ($wsus) { "its WSUS server ($($closed -join ', '))" } else { "$($closed -join ', '), where Windows Update downloads from" }
                $blockers += "this computer can't reach ${where}: open it in the firewall"
            }
        }
    }
    try {
        if (@(Get-CimInstance -ClassName Win32_Battery -ErrorAction Stop | Where-Object { $_.BatteryStatus -in 1, 4, 5 }).Count -gt 0) {
            $blockers += 'the computer is on battery: plug it in'
        }
    }
    catch { }
    try {
        $network = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
        $connection = $network::GetInternetConnectionProfile()
        if ($connection -and "$($connection.GetConnectionCost().NetworkCostType)" -notin 'Unrestricted', 'Unknown') {
            $blockers += "the connection ($($connection.ProfileName)) is metered: turn that off in Settings > Network, or allow downloads over metered connections in Windows Update > Advanced options"
        }
    }
    catch { }
    return $blockers
}

# The progress of a Windows Update job until it ends: a bar in the window, with the update it is on when there are
# several, and lines for the Script Manager and the logs, which do not show the bar: at each 10% (or every 2 minutes
# of a download, 5 of the rest, when it does not move), and the title of each update when it starts on it. A download
# also shows what was really received and how fast, and says why when nothing comes.
function Wait-UpdateJob($Job, [string]$Activity, [string]$Kind) {
    # Start.ps1 hides the progress bars for its own downloads, and the tools it runs inherit that: shown here.
    $ProgressPreference = 'Continue'
    $start = Get-Date
    $lastStep = -1
    $lastLine = $start
    $lastIndex = -1
    $count = 0
    try { $count = [int]$Job.Updates.Count } catch { }
    $heartbeat = if ($Kind -eq 'Download') { 2 } else { 5 }
    $sampled = $start
    $doStart = $null
    $netStart = $null
    $received = 0.0
    $receivedRate = 0.0
    $netReceived = 0.0
    $netRate = 0.0
    $warned = $false
    if ($Kind -eq 'Download') {
        foreach ($blocker in @(Get-DownloadBlockers)) { Write-Warn "Windows Update may download nothing: $blocker." }
        $doStart = Get-DownloadBytes
        $netStart = Get-NetworkBytes
    }
    while (-not $Job.IsCompleted) {
        $elapsed = (Get-Date) - $start
        $percent = -1
        $detail = @()
        $title = ''
        if ($Kind -ne 'Search') {
            try {
                $progress = $Job.GetProgress()
                $percent = [math]::Min(100, [math]::Max(0, [int]$progress.PercentComplete))
                $index = [int]$progress.CurrentUpdateIndex
                if ($count -gt 1) {
                    $detail += "update $([math]::Min($index + 1, $count)) of $count"
                    try { $title = "$($Job.Updates.Item($index).Title)" } catch { }
                    if ($index -ne $lastIndex -and $title) {
                        Write-Info "  $([math]::Min($index + 1, $count))/$count`: $title"
                        $lastIndex = $index
                    }
                }
                if ($Kind -eq 'Download') {
                    $detail += switch ([int]$progress.CurrentUpdateDownloadPhase) { 1 { 'preparing' } 3 { 'verifying' } default { 'downloading' } }
                    if ([double]$progress.TotalBytesToDownload -gt 0) { $detail += "$(Format-UpgradeSize $progress.TotalBytesDownloaded) of $(Format-UpgradeSize $progress.TotalBytesToDownload)" }
                }
                else {
                    $detail += 'installing'
                }
            }
            catch { }
        }
        # What really arrives, every 10 seconds: from Delivery Optimization, else what the network receives.
        if ($Kind -eq 'Download' -and ((Get-Date) - $sampled).TotalSeconds -ge 10) {
            $now = Get-Date
            $seconds = [math]::Max(1, ($now - $sampled).TotalSeconds)
            if ($null -ne $doStart) {
                $files = Get-DownloadBytes
                if ($null -ne $files) {
                    $total = 0.0
                    foreach ($id in $files.Keys) { $total += [math]::Max(0, $files[$id] - $(if ($doStart.ContainsKey($id)) { $doStart[$id] } else { 0 })) }
                    $receivedRate = [math]::Max(0, $total - $received) / $seconds
                    $received = $total
                }
            }
            if ($null -ne $netStart) {
                $current = Get-NetworkBytes
                if ($null -ne $current) {
                    $total = [math]::Max(0, $current - $netStart)
                    $netRate = [math]::Max(0, $total - $netReceived) / $seconds
                    $netReceived = $total
                }
            }
            $sampled = $now
            if (-not $warned -and $elapsed.TotalMinutes -ge 5 -and $received -lt 1MB -and ($null -eq $netStart -or $netReceived / $elapsed.TotalSeconds -lt 50KB)) {
                $warned = $true
                $why = @(Get-DownloadBlockers -Network)
                Write-Warn "Nothing received in 5 minutes: $(if ($why) { $why -join '; ' } else { 'the services, the proxy and the download servers look fine: look at what Settings > Windows Update says, and the WindowsUpdateClient and Bits-Client event logs' })."
            }
        }
        if ($Kind -eq 'Download') {
            if ($received -gt 0) { $detail += "received $(Format-UpgradeSize $received) at $('{0:N1}' -f ($receivedRate / 1MB)) MB/s" }
            elseif ($null -ne $netStart -and $netReceived -gt 0) { $detail += "network $('{0:N1}' -f ($netRate / 1MB)) MB/s" }
        }
        $time = '{0:hh\:mm\:ss}' -f $elapsed
        $status = if ($percent -ge 0) { "$percent% - $($detail -join ', ') - $time elapsed" } else { "$time elapsed" }
        $bar = @{ Activity = $Activity; Status = $status; PercentComplete = $percent }
        if ($title) { $bar.CurrentOperation = $title }
        Write-Progress @bar
        $step = if ($percent -ge 0) { [math]::Floor($percent / 10) } else { -1 }
        if ($step -gt $lastStep -or ((Get-Date) - $lastLine).TotalMinutes -ge $heartbeat) {
            Write-Info "$Activity`: $status"
            $lastStep = [math]::Max($step, $lastStep)
            $lastLine = Get-Date
        }
        Start-Sleep -Seconds 2
    }
    Write-Progress -Activity $Activity -Completed
}
# A search ($Worker: a searcher), download (a downloader) or installation (an installer) run as a job of Windows
# Update, with its progress. When Windows Update refuses the job, as before, without progress. Stopped (Ctrl+C),
# the job is stopped too.
# A search that ends with 0x80244010 (WU_E_PT_EXCEEDED_MAX_SERVER_TRIPS) needed more round trips to the update
# server than one search allows, as the first one after the Windows Update cache was reset often does: each new
# search goes on where the last one stopped, so it is searched again, up to 10 times.
function Invoke-UpdateJob($Worker, [string]$Kind, [string]$Activity, [string]$Criteria) {
    for ($attempt = 1; ; $attempt++) {
        try {
            return Invoke-UpdateJobOnce -Worker $Worker -Kind $Kind -Activity $Activity -Criteria $Criteria
        }
        catch {
            $tooManyTrips = $false
            for ($exception = $_.Exception; $exception; $exception = $exception.InnerException) {
                if ($exception.HResult -eq -2145107952 -or "$($exception.Message)" -match '0x80244010') { $tooManyTrips = $true }
            }
            if ($Kind -ne 'Search' -or -not $tooManyTrips -or $attempt -ge 10) { throw }
            Write-Info "Windows Update needs more round trips to its server for this search (0x80244010, usual after a reset of its cache): searching again, attempt $($attempt + 1) of 10."
        }
    }
}

function Invoke-UpdateJobOnce($Worker, [string]$Kind, [string]$Activity, [string]$Criteria) {
    $job = $null
    try {
        $callback = Get-UpdateCallback
        $job = switch ($Kind) {
            'Search' { $Worker.BeginSearch($Criteria, $callback, $null) }
            'Download' { $Worker.BeginDownload($callback, $callback, $null) }
            'Install' { $Worker.BeginInstall($callback, $callback, $null) }
        }
    }
    catch {
        Write-Info "No progress shown ($($_.Exception.Message)): waiting for Windows Update."
    }
    if (-not $job) {
        switch ($Kind) {
            'Search' { return $Worker.Search($Criteria) }
            'Download' { return $Worker.Download() }
            'Install' { return $Worker.Install() }
        }
    }
    try {
        Wait-UpdateJob -Job $job -Activity $Activity -Kind $Kind
        switch ($Kind) {
            'Search' { return $Worker.EndSearch($job) }
            'Download' { return $Worker.EndDownload($job) }
            'Install' { return $Worker.EndInstall($job) }
        }
    }
    finally {
        if (-not $job.IsCompleted) {
            # The bar Wait-UpdateJob shows: removed (it would stay with Start.ps1's hidden progress).
            $ProgressPreference = 'Continue'
            Write-Progress -Activity $Activity -Completed
            try { $job.RequestAbort() } catch { }
        }
        try { $job.CleanUp() } catch { }
    }
}

function Get-UpdateResultName($Code) {
    switch ([int]$Code) { 2 { return 'succeeded' } 3 { return 'succeeded with errors' } 4 { return 'failed' } 5 { return 'stopped' } }
    return "result $Code"
}

# Installs the target version, when the computer has an older one: the offer of the scripts' own search (-Found, its
# updates), else from Windows Update itself, also on a WSUS computer (WSUS only offers a new version of Windows that
# was approved on it). A new search does not always offer it again, and can take 10 minutes. Not while the firmware
# must change first.
function Install-WindowsUpgrade($Target, $Current, $Session, $Found) {
    if (-not $Target -or (Compare-WindowsVersion $Current $Target) -ge 0) { return }
    if ($UpgradeState.FirmwareChangeNeeded -or $UpgradeState.RestartNeeded) {
        Write-Warn "$($Target.Product) $($Target.Version) is not installed now: the fixes made need a restart (and the firmware switched to UEFI) first. Run this again after."
        return
    }
    Write-Stage "Upgrading to $($Target.Product) $($Target.Version)"
    $wanted = [regex]::Escape("$($Target.Product), version $($Target.Version)")
    $offer = $null
    if ($Found) { $offer = @(foreach ($update in $Found) { if ("$($update.Title)" -match $wanted -and -not $update.IsInstalled) { $update } }) | Select-Object -First 1 }
    if ($offer) {
        Write-Info "Offered by the search above: $($offer.Title)"
    }
    else {
        try {
            $searcher = $Session.CreateUpdateSearcher()
            $searcher.ServerSelection = 2
            Write-Info "Searching Windows Update for $($Target.Product) $($Target.Version) (it can take 10 minutes)"
            $searchResult = Invoke-UpdateJob -Worker $searcher -Kind Search -Activity "Searching Windows Update for $($Target.Product) $($Target.Version)" -Criteria 'IsInstalled=0 and IsHidden=0'
            $offer = @($searchResult.Updates | Where-Object { "$($_.Title)" -match $wanted }) | Select-Object -First 1
        }
        catch {
            Write-Warn "Windows Update could not be searched for the new version: $($_.Exception.Message)"
        }
    }
    if (-not $offer) {
        Write-Warn "Windows Update does not offer $($Target.Product) $($Target.Version) to this computer (not ready for it, held back by Microsoft, or the policy not read yet). Test-UpgradeReadiness.ps1 says why. To upgrade anyway: mount its ISO and run setup.exe /auto upgrade /dynamicupdate disable /eula accept"
        return
    }
    try {
        if (-not $offer.EulaAccepted) { $offer.AcceptEula() }
        $updates = New-UpdateCollection
        [void]$updates.Add($offer)
        Write-Info "Step 1 of 2, download: $($offer.Title), several GB"
        $downloader = $Session.CreateUpdateDownloader()
        $downloader.Updates = $updates
        $download = Invoke-UpdateJob -Worker $downloader -Kind Download -Activity "Step 1 of 2: downloading $($offer.Title)"
        Write-Info "Download: $(Get-UpdateResultName $download.ResultCode)"
        if ($download.ResultCode -notin 2, 3) {
            Write-Warn "$($Target.Product) $($Target.Version) could not be downloaded: run this again (the download goes on where it stopped), or use setup.exe from its ISO."
            return
        }
        Write-Info "Step 2 of 2, installation: Windows prepares the new version while it keeps running (often 30 to 60 minutes)"
        $installer = $Session.CreateUpdateInstaller()
        $installer.ForceQuiet = $true
        $installer.Updates = $updates
        $result = Invoke-UpdateJob -Worker $installer -Kind Install -Activity "Step 2 of 2: installing $($offer.Title)"
        Write-Info "Installation: $(Get-UpdateResultName $result.ResultCode)"
        if ($result.ResultCode -in 2, 3) {
            Write-Ok "$($Target.Product) $($Target.Version) is ready: it is finished at the next restart, which takes a while (Working on updates, and several restarts). Don't turn the computer off."
        }
        else {
            Write-Warn "$($Target.Product) $($Target.Version) was not installed ($(Get-UpdateResultName $result.ResultCode)). Try setup.exe from its ISO, which says why."
        }
    }
    catch {
        Write-Warn "$($Target.Product) $($Target.Version) could not be installed: $($_.Exception.Message)"
    }
}

# ----------------- Run alone -----------------

# The log of this run, in C:\ProgramData\MOSE\<tool>: its transcript, opened in Notepad when it ends, unless -Silent
# (or nobody is at this computer: a remote session, a scheduled task).
function Start-ToolLog([string]$Name) {
    $folder = Join-Path $env:ProgramData "MOSE\$Name"
    $path = Join-Path $folder "$($Name)_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
    try { New-Item -ItemType Directory -Path $folder -Force | Out-Null; Start-Transcript -LiteralPath $path | Out-Null; return $path } catch { return '' }
}
function Stop-ToolLog([string]$Path) {
    if (-not $Path) { return }
    try { Stop-Transcript | Out-Null } catch { }
    if ($Silent -or -not [Environment]::UserInteractive -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    try { Start-Process -FilePath (Join-Path $env:windir 'notepad.exe') -ArgumentList "`"$Path`"" } catch { }
}

if ($MyInvocation.InvocationName -ne '.') {
    $toolLog = Start-ToolLog 'Test-UpgradeReadiness'
    try {
        $ErrorActionPreference = 'Stop'
        $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell session (Run as Administrator).' }
        $current = Get-WindowsVersionInfo
        Write-Info "This computer: $($current.Caption), version $($current.Version) (build $($current.Build))"
        if (-not $current.Client) {
            Write-Info "$($current.Kind) gets no new version through Windows Update: nothing to check."
            return
        }
        $target = if ($Version) {
            [pscustomobject]@{ Product = $(if ($current.Product -eq 'Windows 10' -and $Version -le '22H2') { 'Windows 10' } elseif ((Get-ProductNumber $current.Product) -gt 11) { $current.Product } else { 'Windows 11' }); Version = $Version.ToUpperInvariant() }
        }
        else { Get-NextWindowsVersion $current }
        if (-not $target) {
            Write-Ok "This computer has the newest version this script knows ($($current.Product) $($current.Version))."
            return
        }
        Write-Info "$($target.Product) $($target.Version): $(Get-UpgradeReadiness $target.Version)"
        Invoke-UpgradeDoctor -Version $target.Version -Product $target.Product -Silent:$Silent
        Write-Info "$($target.Product) $($target.Version) now: $(Get-UpgradeReadiness $target.Version)"
    }
    catch {
        # Said in the log before it closes, then as before.
        Write-Host "[!] $($_.Exception.Message)" -ForegroundColor Yellow
        throw
    }
    finally {
        Stop-ToolLog $toolLog
    }
}
