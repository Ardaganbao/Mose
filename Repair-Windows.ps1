<#
.SYNOPSIS
    Repairs Windows: its component store with DISM, then its system files with SFC.

.DESCRIPTION
    1. DISM checks the component store, the copies of the Windows files that updates and SFC use (CheckHealth,
       then ScanHealth).
    2. When it is damaged, DISM repairs it (RestoreHealth) from Windows Update, or from -Source.
    3. SFC (sfc /scannow) checks the system files and replaces the damaged ones from the store. This script then
       says, from SFC's log (CBS.log), which files were repaired and which could not be.
    Each step shows its progress. It often takes 15 to 60 minutes. The computer is not restarted.

.PARAMETER Source
    Where DISM takes the files to repair from, instead of Windows Update (a WSUS computer gets none from WSUS):
    a mounted ISO of the same version of Windows (D:), its install.wim or install.esd, or the Windows folder of a
    mounted image. Without it, a mounted ISO is offered when Windows Update does not give the files.

.PARAMETER ScanOnly
    Only checks (DISM ScanHealth, sfc /verifyonly): nothing is repaired.

.PARAMETER Silent
    Asks nothing: when Windows Update does not give the repair files and a Windows ISO is mounted, the store is
    repaired from it without a question.

.NOTES
    Run as Administrator.
#>
[CmdletBinding()]
param(
    [string]$Source,

    [switch]$ScanOnly,

    [switch]$Silent
)

function Write-Stage($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Info($msg) { Write-Host "[*] $msg" -ForegroundColor Gray }
function Write-Warn($msg) { Write-Host "[!] $msg" -ForegroundColor Yellow }
function Write-Ok($msg) { Write-Host "[ok] $msg" -ForegroundColor Green }

function Format-Elapsed([datetime]$Start) { return '{0:hh\:mm\:ss}' -f ((Get-Date) - $Start) }

# Windows waits for a restart to finish installing updates: DISM and SFC may then refuse to repair.
function Test-PendingRestart {
    return (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path -LiteralPath (Join-Path $env:windir 'WinSxS\pending.xml'))
}

# Runs a program of Windows (sfc, dism) and shows its progress: its percentages as a bar, with a line at each 10%
# for the Script Manager and the logs, and its other lines as they come. Returns its exit code and its lines.
function Invoke-ToolWithProgress([string]$FilePath, [string]$Arguments, [string]$Activity, [Text.Encoding]$Encoding) {
    # Start.ps1 hides the progress bars for its own downloads, and the tools it runs inherit that: shown here.
    $ProgressPreference = 'Continue'
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $FilePath
    $info.Arguments = $Arguments
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.StandardOutputEncoding = $Encoding
    # Its input closed: a question (DISM's "Restart now? (Y/N)") would wait unseen, as its line has no end.
    $info.RedirectStandardInput = $true
    $process = [System.Diagnostics.Process]::Start($info)
    $process.StandardInput.Close()
    $lines = New-Object System.Collections.Generic.List[string]
    $buffer = New-Object char[] 512
    $text = New-Object System.Text.StringBuilder
    $start = Get-Date
    $lastStep = -1
    $done = $false
    while (-not $done) {
        # The percentages come on one line, each after a carriage return: a line ends at either.
        $count = $process.StandardOutput.Read($buffer, 0, $buffer.Length)
        $ready = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt $count; $i++) {
            $char = $buffer[$i]
            if ($char -eq [char]13 -or $char -eq [char]10) {
                if ($text.Length -gt 0) { $ready.Add($text.ToString()); [void]$text.Clear() }
            }
            else {
                [void]$text.Append($char)
            }
        }
        if ($count -le 0) {
            $done = $true
            if ($text.Length -gt 0) { $ready.Add($text.ToString()) }
        }
        foreach ($raw in $ready) {
            $line = $raw.Trim()
            if (-not $line) { continue }
            if ($line.Length -lt 120 -and $line -match '(\d{1,3})(?:[.,]\d+)?\s*%') {
                $percent = [math]::Min(100, [int]$Matches[1])
                $time = Format-Elapsed $start
                Write-Progress -Activity $Activity -Status "$percent% - $time elapsed" -PercentComplete $percent
                $step = [math]::Floor($percent / 10)
                if ($step -gt $lastStep) {
                    Write-Info "$Activity`: $percent% ($time)"
                    $lastStep = $step
                }
                continue
            }
            $lines.Add($line)
            Write-Host "    $line"
        }
    }
    $process.WaitForExit()
    Write-Progress -Activity $Activity -Completed
    return [pscustomobject]@{ ExitCode = $process.ExitCode; Lines = $lines.ToArray() }
}

# What DISM's errors mean here, and what to do.
function Get-DismErrorText([string]$Code) {
    switch ($Code) {
        '800F081F' { return "Windows could not find the files to repair from: Windows Update is not reachable or not allowed, or this is a WSUS computer (WSUS gives no repair files). Give an ISO of the same version of Windows with -Source, or turn on the policy 'Specify settings for optional component installation and component repair' with 'Download repair content directly from Windows Update'." }
        '800F0906' { return 'The repair files could not be downloaded (no Internet, a proxy, or WSUS). Give an ISO of the same version of Windows with -Source.' }
        '800F0907' { return "A policy forbids downloading the repair files ('Specify settings for optional component installation and component repair'). Give an ISO of the same version of Windows with -Source, or change the policy." }
        '800F0950' { return 'The repair files could not be found or downloaded. Give an ISO of the same version of Windows with -Source.' }
        '800F082F' { return 'Windows waits for a restart: restart the computer, then run this again.' }
        '800F0806' { return 'Updates wait for a restart to finish: restart the computer, then run this again.' }
        '80070005' { return 'Access denied: run this as administrator, and check that no antivirus blocks DISM.' }
    }
    return "See $env:windir\Logs\DISM\dism.log."
}

function Get-HealthText($State) {
    switch ("$State") {
        'Healthy' { return 'no damage found' }
        'Repairable' { return 'damaged, and repairable' }
        'NonRepairable' { return 'damaged beyond what DISM can repair' }
    }
    return "$State"
}

# The source for DISM: a folder as it is; a drive (a mounted ISO) as its sources\install.wim or install.esd; a .wim or
# .esd as WIM:<file>:<index> or ESD:..., with the image of this edition of Windows.
function Resolve-RepairSource([string]$Path) {
    $item = $Path.Trim().TrimEnd('\')
    if ($item -match '^[A-Za-z]:$') {
        $file = @('install.wim', 'install.esd' | ForEach-Object { Join-Path "$item\sources" $_ } | Where-Object { Test-Path -LiteralPath $_ }) | Select-Object -First 1
        if (-not $file) { throw "No sources\install.wim or install.esd on $item`: mount an ISO of Windows there, or give the file." }
        $item = $file
    }
    if (-not (Test-Path -LiteralPath $item)) { throw "-Source not found: $Path" }
    if ((Get-Item -LiteralPath $item).PSIsContainer) {
        Write-Info "Repair source: $item"
        return $item
    }
    $kind = [IO.Path]::GetExtension($item).TrimStart('.').ToUpperInvariant()
    if ($kind -notin 'WIM', 'ESD') { throw "-Source is a folder, a drive, or a .wim or .esd file, not $Path." }
    $windows = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $images = @(Get-WindowsImage -ImagePath $item)
    $match = $null
    foreach ($image in $images) {
        $detail = Get-WindowsImage -ImagePath $item -Index $image.ImageIndex
        if ("$($detail.EditionId)" -eq "$($windows.EditionID)") { $match = $detail; break }
    }
    if (-not $match) {
        $match = Get-WindowsImage -ImagePath $item -Index $images[0].ImageIndex
        Write-Warn "No image of $($windows.EditionID) in $item`: image $($match.ImageIndex) ($($match.ImageName)) is used."
    }
    $imageBuild = ([version]"$($match.Version)").Build
    if ($imageBuild -ne [int]$windows.CurrentBuild) {
        Write-Warn "$item is build $imageBuild and this Windows build $($windows.CurrentBuild): DISM repairs from the same version of Windows, and may not find what it needs there."
    }
    Write-Info "Repair source: $item, image $($match.ImageIndex) ($($match.ImageName))"
    return "$($kind):$($item):$($match.ImageIndex)"
}

# A mounted ISO (or a USB key) of Windows: its drive, else $null.
function Find-MountedWindowsSource {
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        if ("$($drive.DriveType)" -notin 'CDRom', 'Removable', 'Fixed' -or -not $drive.IsReady -or $drive.Name -eq "$env:SystemDrive\") { continue }
        foreach ($name in 'install.wim', 'install.esd') {
            if (Test-Path -LiteralPath (Join-Path $drive.RootDirectory.FullName "sources\$name")) { return $drive.Name.TrimEnd('\') }
        }
    }
    return $null
}

# One check of DISM (CheckHealth or ScanHealth): the state of the store.
function Invoke-DismCheck([string]$Mode, [string]$Duration) {
    Write-Info "DISM $Mode ($Duration)"
    $start = Get-Date
    $parameters = @{ Online = $true }
    $parameters[$Mode] = $true
    $result = Repair-WindowsImage @parameters
    Write-Info "DISM $Mode`: $(Get-HealthText $result.ImageHealthState) ($(Format-Elapsed $start))"
    return "$($result.ImageHealthState)"
}

# DISM RestoreHealth: $true when the store is repaired. When Windows Update does not give the files and a Windows
# ISO is mounted, offers to repair from it (-Silent: repairs from it).
function Invoke-StoreRepair([string]$SourcePath, [switch]$Silent) {
    $parameters = @{ Online = $true; RestoreHealth = $true; NoRestart = $true }
    if ($SourcePath) {
        $parameters.Source = $SourcePath
        $parameters.LimitAccess = $true
        Write-Info "DISM RestoreHealth from $SourcePath (often 10 to 30 minutes; it can stay a long time at the same percentage)"
    }
    else {
        Write-Info 'DISM RestoreHealth from Windows Update (often 10 to 30 minutes; it can stay a long time at the same percentage)'
    }
    $start = Get-Date
    try {
        $result = Repair-WindowsImage @parameters
        Write-Info "DISM RestoreHealth: $(Get-HealthText $result.ImageHealthState) ($(Format-Elapsed $start))"
        return "$($result.ImageHealthState)" -eq 'Healthy'
    }
    catch {
        $code = '{0:X8}' -f $_.Exception.HResult
        Write-Warn "DISM could not repair the store (0x$code, $($_.Exception.Message.Trim()))."
        Write-Warn "  $(Get-DismErrorText $code)"
        if (-not $SourcePath -and $code -in '800F081F', '800F0906', '800F0907', '800F0950') {
            $mounted = Find-MountedWindowsSource
            if (-not $mounted) {
                Write-Info 'Mount an ISO of the same version of Windows (double-click it), then run: .\Repair-Windows.ps1 -Source D: (its drive).'
                return $false
            }
            if ($Silent) {
                Write-Info "A Windows ISO is mounted on $mounted`: repairing from it without a question (-Silent)."
                return Invoke-StoreRepair -SourcePath (Resolve-RepairSource $mounted)
            }
            $answer = "$(Read-Host -Prompt "A Windows ISO is mounted on $mounted. Repair from it? [y/N]")".Trim()
            if ($answer -match '^(y|yes|o|oui)$') {
                return Invoke-StoreRepair -SourcePath (Resolve-RepairSource $mounted)
            }
        }
        return $false
    }
}

# What SFC did, from its lines in CBS.log since it started (in English whatever the language of Windows).
function Get-SfcSummary([datetime]$Since, [string]$Path = (Join-Path $env:windir 'Logs\CBS\CBS.log')) {
    $repaired = New-Object System.Collections.Generic.List[string]
    $failed = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $Path) {
        # CBS.log stays open by Windows: read it while it writes.
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $reader = New-Object IO.StreamReader($stream)
        try {
            while ($null -ne ($line = $reader.ReadLine())) {
                if ($line.IndexOf('[SR]') -lt 0 -or $line -notmatch '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})') { continue }
                if ([datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) -lt $Since) { continue }
                if ($line -match '\[SR\] (?:Cannot repair member file|Could not reproject corrupted file)\s*(.*)$') {
                    $failed.Add($Matches[1].Trim())
                }
                elseif ($line -match '\[SR\] (?:Repairing corrupted file|Repaired file)\s*(.*)$') {
                    $file = $Matches[1].Trim()
                    if ($file -match '^\\\?\?\\(.+?) from store') { $file = $Matches[1] }
                    elseif ($file -match '^(.+?) by copying') { $file = $Matches[1] }
                    $repaired.Add($file)
                }
            }
        }
        finally {
            $reader.Dispose()
        }
    }
    return [pscustomobject]@{ Repaired = @($repaired | Select-Object -Unique); Failed = @($failed | Select-Object -Unique) }
}

# ----------------- Run -----------------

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
    $toolLog = Start-ToolLog 'Repair-Windows'
    try {
        $ErrorActionPreference = 'Stop'
        $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell session (Run as Administrator).' }
        if (-not (Get-Command Repair-WindowsImage -ErrorAction SilentlyContinue)) { throw "PowerShell's DISM module is missing: it comes with Windows 8 and Windows Server 2012 and later." }
        $problems = @()
        $sourcePath = if ($Source) { Resolve-RepairSource $Source } else { '' }
        if (Test-PendingRestart) {
            Write-Warn 'Windows waits for a restart to finish installing updates: DISM and SFC may refuse to repair before it. If they do, restart and run this again.'
        }

        Write-Stage 'Step 1 of 3: checking the component store (DISM)'
        $state = Invoke-DismCheck -Mode CheckHealth -Duration 'a few seconds'
        $state = Invoke-DismCheck -Mode ScanHealth -Duration 'often 5 to 20 minutes'

        Write-Stage 'Step 2 of 3: repairing the component store (DISM RestoreHealth)'
        if ($state -eq 'Healthy') {
            Write-Ok 'The component store is not damaged: nothing to repair.'
        }
        elseif ($ScanOnly) {
            Write-Warn 'The component store is damaged: not repaired (-ScanOnly). Run this without -ScanOnly to repair it.'
            $problems += 'component store damaged'
        }
        elseif ($state -eq 'NonRepairable') {
            Write-Warn 'DISM cannot repair this component store. Repair Windows with an in-place upgrade: run setup.exe from an ISO of the same version of Windows and keep the files and apps.'
            $problems += 'component store not repairable'
        }
        elseif (Invoke-StoreRepair -SourcePath $sourcePath -Silent:$Silent) {
            Write-Ok 'The component store is repaired.'
        }
        else {
            $problems += 'component store not repaired'
        }

        Write-Stage 'Step 3 of 3: checking the system files (SFC)'
        $sfcMode = if ($ScanOnly) { '/verifyonly' } else { '/scannow' }
        # From a 32-bit PowerShell, System32 is the 32-bit one, where SFC does not start.
        $system = if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) { 'Sysnative' } else { 'System32' }
        Write-Info "sfc $sfcMode (often 10 to 20 minutes)"
        $sfcStart = (Get-Date).AddSeconds(-5)
        $sfc = Invoke-ToolWithProgress -FilePath (Join-Path $env:windir "$system\sfc.exe") -Arguments $sfcMode -Activity 'SFC: checking the system files' -Encoding ([Text.Encoding]::Unicode)
        $summary = Get-SfcSummary -Since $sfcStart
        if ($summary.Repaired.Count -gt 0) {
            Write-Ok "SFC repaired $($summary.Repaired.Count) file(s):"
            $summary.Repaired | Select-Object -First 15 | ForEach-Object { Write-Host "    $_" }
            if ($summary.Repaired.Count -gt 15) { Write-Host "    ... and $($summary.Repaired.Count - 15) more" }
            Write-Warn 'Restart the computer: some repaired files are only replaced at the restart.'
        }
        if ($summary.Failed.Count -gt 0) {
            Write-Warn "SFC could not repair $($summary.Failed.Count) file(s):"
            $summary.Failed | Select-Object -First 15 | ForEach-Object { Write-Host "    $_" }
            if ($summary.Failed.Count -gt 15) { Write-Host "    ... and $($summary.Failed.Count - 15) more" }
            Write-Warn 'Restart and run this again; if they stay, repair Windows with an in-place upgrade (setup.exe from an ISO of the same version, keeping the files and apps).'
            $problems += 'system files not repaired'
        }
        if ($summary.Repaired.Count -eq 0 -and $summary.Failed.Count -eq 0) {
            if ($sfc.ExitCode -eq 0) { Write-Ok 'SFC found no damaged system file.' }
            else { Write-Warn "SFC ended with code $($sfc.ExitCode): see its message above." }
        }
        Write-Info "Details: $env:windir\Logs\CBS\CBS.log (SFC) and $env:windir\Logs\DISM\dism.log (DISM)."

        if ($problems.Count -gt 0) {
            Write-Warn "Not everything is repaired: $($problems -join ', ')."
            exit 1
        }
        Write-Ok 'Windows checked and repaired.'
        exit 0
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
