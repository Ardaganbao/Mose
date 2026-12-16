<#
.SYNOPSIS
    Deletes the backups that Force-Online-WU.ps1 and Force-WSUS-Client.ps1 leave when they reset Windows Update.

.DESCRIPTION
    Those scripts rename C:\Windows\SoftwareDistribution and C:\Windows\System32\catroot2 to
    <name>.bak_<yyyyMMdd>_<HHmmss>, and Windows makes new ones. Once Windows Update works again, the
    backups only take space. This lists them with their size, and asks before deleting them.

.PARAMETER OlderThanDays
    Only the backups at least this many days old. Default: 0, all of them.

.PARAMETER Force
    Deletes them without asking.

.PARAMETER Silent
    Asks nothing, as -Force: the name the other tools use.

.NOTES
    Run as Administrator. -WhatIf only lists them.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateRange(0, 3650)]
    [int]$OlderThanDays = 0,

    [switch]$Force,

    [switch]$Silent
)

$ErrorActionPreference = 'Stop'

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

$toolLog = Start-ToolLog 'Clean-WU-Backup'
try {

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { throw "Run this script from an elevated PowerShell session (Run as Administrator)." }

    function Get-FolderSize {
        param([string]$Path)
        $size = [long]0
        foreach ($file in @(Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue)) { $size += $file.Length }
        return $size
    }

    function Format-Size {
        param([long]$Bytes)
        if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
        return '{0:N0} MB' -f ($Bytes / 1MB)
    }

    # Only folders named exactly as the two scripts name them, where they make them; never a link.
    $places = @(
        @{ Parent = $env:windir; Name = 'SoftwareDistribution' }
        @{ Parent = (Join-Path $env:windir 'System32'); Name = 'catroot2' }
    )
    $backups = @(foreach ($place in $places) {
            foreach ($folder in @(Get-ChildItem -LiteralPath $place.Parent -Directory -Force -Filter "$($place.Name).bak_*")) {
                $date = [datetime]::MinValue
                if ($folder.Name -notmatch "^$($place.Name)\.bak_(\d{8}_\d{6})$" -or
                    -not [datetime]::TryParseExact($Matches[1], 'yyyyMMdd_HHmmss', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$date) -or
                    ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    $date -gt (Get-Date).AddDays(-$OlderThanDays)) {
                    continue
                }
                [pscustomobject]@{ Path = $folder.FullName; Date = $date; Size = Get-FolderSize $folder.FullName }
            }
        })

    if ($backups.Count -eq 0) {
        Write-Host "No Windows Update backup$(if ($OlderThanDays) { " of $OlderThanDays days or more" }) to delete." -ForegroundColor Green
        return
    }

    $total = [long]0
    Write-Host "Windows Update backups:" -ForegroundColor Cyan
    foreach ($backup in ($backups | Sort-Object -Property Date)) {
        $total += $backup.Size
        Write-Host ("  {0:dd/MM/yyyy HH:mm}  {1,9}  {2}" -f $backup.Date, (Format-Size $backup.Size), $backup.Path)
    }

    if (-not $Force -and -not $Silent -and -not $WhatIfPreference) {
        $answer = "$(Read-Host -Prompt "Delete $($backups.Count) backup folder(s), $(Format-Size $total)? This can't be undone [y/N]")".Trim()
        if ($answer -notmatch '^(y|yes|o|oui)$') {
            Write-Host "Nothing was deleted." -ForegroundColor Yellow
            return
        }
    }

    $freed = [long]0
    foreach ($backup in $backups) {
        if (-not $PSCmdlet.ShouldProcess($backup.Path, 'Delete')) {
            continue
        }
        # rd: it takes the long paths of the update cache (\\?\), and removes a link without what it points to.
        & $env:ComSpec /d /c "rd /s /q `"\\?\$($backup.Path)`" 2>nul"
        if (Test-Path -LiteralPath $backup.Path) {
            $left = Get-FolderSize $backup.Path
            $freed += $backup.Size - $left
            Write-Host "[!] Not all of $($backup.Path) could be deleted ($(Format-Size $left) left, in use?). Restart the computer and run this again." -ForegroundColor Yellow
        }
        else {
            $freed += $backup.Size
            Write-Host "[*] Deleted $($backup.Path)" -ForegroundColor Gray
        }
    }
    if (-not $WhatIfPreference) {
        Write-Host "Freed $(Format-Size $freed)." -ForegroundColor Green
    }
}
catch {
    # Said in the log before it closes, then as before.
    Write-Host "[!] $($_.Exception.Message)" -ForegroundColor Yellow
    throw
}
finally {
    Stop-ToolLog $toolLog
}
