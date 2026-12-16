<#
.SYNOPSIS
    Cleans the component store (C:\Windows\WinSxS) with DISM: the old versions that updates leave, with /ResetBase.

.DESCRIPTION
    1. DISM analyzes the store (/AnalyzeComponentStore): its real size, what can be cleaned, and whether a cleanup
       is recommended.
    2. After a confirmation (with -Silent: when DISM recommends it, without a question), DISM removes the versions that newer updates replaced (/StartComponentCleanup) and,
       with /ResetBase, makes the versions installed now the base: the updates installed so far can then no longer
       be uninstalled. It often frees several GB, and takes 10 to 60 minutes.
    Each step shows its progress, and the end the space freed on C:.

.PARAMETER AnalyzeOnly
    Only the analysis: nothing is cleaned.

.PARAMETER KeepUninstall
    Without /ResetBase: the installed updates can still be uninstalled. It frees less.

.PARAMETER Force
    Cleans without asking, even when DISM does not recommend it.

.PARAMETER Silent
    Asks nothing: DISM analyzes the store, and the script cleans it only when DISM recommends a cleanup (with
    /ResetBase, unless -KeepUninstall). For the Script Manager's Silent tick box, a remote session or a scheduled
    task.

.NOTES
    Run as Administrator.
#>
[CmdletBinding()]
param(
    [switch]$AnalyzeOnly,

    [switch]$KeepUninstall,

    [switch]$Force,

    [switch]$Silent
)

function Write-Stage($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Info($msg) { Write-Host "[*] $msg" -ForegroundColor Gray }
function Write-Warn($msg) { Write-Host "[!] $msg" -ForegroundColor Yellow }
function Write-Ok($msg) { Write-Host "[ok] $msg" -ForegroundColor Green }

function Format-Elapsed([datetime]$Start) { return '{0:hh\:mm\:ss}' -f ((Get-Date) - $Start) }

function Format-Size([double]$Bytes) {
    if ([math]::Abs($Bytes) -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    return '{0:N0} MB' -f ($Bytes / 1MB)
}

function Get-FreeSpace { return [double](New-Object IO.DriveInfo($env:SystemDrive)).AvailableFreeSpace }

# Windows waits for a restart to finish installing updates: DISM does not clean the store before it.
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

# What DISM's exit codes mean here, and what to do.
function Get-DismErrorText([int]$Code) {
    switch ('{0:X8}' -f $Code) {
        '800F0806' { return 'Updates wait for a restart to finish: restart the computer, then run this again.' }
        '800F082F' { return 'Windows waits for a restart: restart the computer, then run this again.' }
        '800F0816' { return 'Another servicing operation is running (Windows Update, an installation): wait until it ends, or restart, then run this again.' }
        '80070005' { return 'Access denied: run this as administrator, and check that no antivirus blocks DISM.' }
        '000002E4' { return 'Elevation required: run this as administrator.' }
    }
    return "See $env:windir\Logs\DISM\dism.log."
}

# The analysis ends with its answer as its last "label : value" line ("Component Store Cleanup Recommended : Yes"),
# in the language of Windows: $true or $false, $null when the word is not known.
function Get-CleanupRecommendation([string[]]$Lines) {
    $answers = @($Lines | Where-Object { $_ -match '\S\s+:\s*\S+\s*$' })
    if ($answers.Count -eq 0) { return $null }
    $value = ($answers[-1] -replace '^.*\s:\s*', '').Trim()
    if ($value -match '^(yes|oui|ja|s[i\u00ED\u00EC]|sim|tak|da|igen|ano|evet|kyll[a\u00E4])$') { return $true }
    if ($value -match '^(no|non|nein|nee|nej|nie|n[a\u00E3]o|nem|ne|hay[i\u0131]r|ei)$') { return $false }
    return $null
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
    $toolLog = Start-ToolLog 'Clean-WinSxS'
    try {
        $ErrorActionPreference = 'Stop'
        $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell session (Run as Administrator).' }
        # From a 32-bit PowerShell, System32 is the 32-bit one, whose DISM does not service this Windows.
        $system = if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) { 'Sysnative' } else { 'System32' }
        $dism = Join-Path $env:windir "$system\dism.exe"
        # DISM writes in the code page of the console it shares with this one.
        $encoding = [Console]::OutputEncoding
        $freeBefore = Get-FreeSpace

        if (Test-PendingRestart) {
            Write-Warn 'Windows waits for a restart to finish installing updates: DISM does not clean the store before it. Restart first.'
            if (-not $AnalyzeOnly -and -not $Force -and -not $Silent) {
                $answer = "$(Read-Host -Prompt 'Go on anyway? [y/N]')".Trim()
                if ($answer -notmatch '^(y|yes|o|oui)$') {
                    Write-Info 'Nothing was done.'
                    exit 0
                }
            }
        }

        Write-Stage "Step 1 of 2: analyzing the component store (DISM /AnalyzeComponentStore, often 1 to 5 minutes)"
        $start = Get-Date
        $analysis = Invoke-ToolWithProgress -FilePath $dism -Arguments '/Online /Cleanup-Image /AnalyzeComponentStore /NoRestart' -Activity 'DISM: analyzing the component store' -Encoding $encoding
        if ($analysis.ExitCode -notin 0, 3010) {
            Write-Warn "DISM could not analyze the component store (code 0x$('{0:X8}' -f $analysis.ExitCode)): $(Get-DismErrorText $analysis.ExitCode)"
            exit 1
        }
        if ($analysis.ExitCode -eq 3010) {
            Write-Warn 'DISM says Windows must restart to finish installing updates: restart before cleaning, or the cleanup may fail or free little.'
        }
        Write-Info "Analyzed in $(Format-Elapsed $start). The size Explorer shows for WinSxS counts the files shared with Windows twice: the real size is above."
        $recommended = Get-CleanupRecommendation $analysis.Lines
        if ($AnalyzeOnly) {
            Write-Info 'Nothing was cleaned (-AnalyzeOnly).'
            exit 0
        }
        if ($Silent) {
            if ($recommended -eq $false) {
                Write-Ok 'DISM does not recommend a cleanup: nothing was cleaned (-Silent).'
                exit 0
            }
            if ($recommended) { Write-Info 'DISM recommends a cleanup: it starts without a question (-Silent).' }
            else { Write-Info "DISM's recommendation could not be read: the cleanup starts without a question (-Silent)." }
        }
        elseif ($recommended -eq $false) {
            Write-Info 'DISM does not recommend a cleanup: it would free little.'
        }

        Write-Stage "Step 2 of 2: cleaning the component store (DISM /StartComponentCleanup$(if (-not $KeepUninstall) { ' /ResetBase' }))"
        if ($KeepUninstall) {
            Write-Info 'DISM removes the versions that newer updates replaced. The installed updates can still be uninstalled.'
        }
        else {
            Write-Warn 'DISM removes the versions that newer updates replaced, and makes the versions installed now the base (/ResetBase): the updates installed so far can then NO LONGER BE UNINSTALLED. This cannot be undone.'
        }
        if (-not $Force -and -not $Silent) {
            $answer = "$(Read-Host -Prompt 'Clean the component store now (10 to 60 minutes)? [y/N]')".Trim()
            if ($answer -notmatch '^(y|yes|o|oui)$') {
                Write-Info 'Nothing was cleaned.'
                exit 0
            }
        }
        Write-Info 'It can stay a long time at the same percentage (often 10% or 20%): DISM is working, let it end.'
        $start = Get-Date
        $arguments = '/Online /Cleanup-Image /StartComponentCleanup' + $(if (-not $KeepUninstall) { ' /ResetBase' }) + ' /NoRestart'
        $cleanup = Invoke-ToolWithProgress -FilePath $dism -Arguments $arguments -Activity 'DISM: cleaning the component store' -Encoding $encoding
        $freed = (Get-FreeSpace) - $freeBefore
        if ($cleanup.ExitCode -notin 0, 3010) {
            Write-Warn "DISM could not clean the component store (code 0x$('{0:X8}' -f $cleanup.ExitCode)): $(Get-DismErrorText $cleanup.ExitCode)"
            exit 1
        }
        Write-Ok "Component store cleaned in $(Format-Elapsed $start): $(Format-Size $freed) freed on $env:SystemDrive ($(Format-Size (Get-FreeSpace)) free now)."
        if ($cleanup.ExitCode -eq 3010) { Write-Warn 'Restart the computer to finish the cleanup.' }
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
