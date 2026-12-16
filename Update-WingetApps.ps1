<#
.SYNOPSIS
    Updates the applications of this computer with winget: all of them (the default), or those named.

.DESCRIPTION
    1. Finds winget (this Windows user's, else the newest installed on the computer, as Install-Winget.ps1 does);
       without it, offers to install it with Install-Winget.ps1 (-Silent installs it).
    2. Lists the updates winget offers (winget upgrade): each application's name, id, version, new version and
       source. Those whose package is only updated when named (or pinned) are listed apart.
    3. Updates them one by one, silently (winget upgrade --id <id> --exact --silent), each with its result:
       updated, restart needed, application in use, blocked by a policy... One that fails does not stop the others.
    Without -Id and -Silent, it asks first: Enter updates all of them, numbers (1,3-5) pick some.
    A transcript of each run is written to C:\ProgramData\MOSE\Winget-Updates.
    Exit code 0 when every update asked for was made (or none was needed), 1 when one failed.

.PARAMETER Id
    The applications to update, by winget id (Mozilla.Firefox) or name, * allowed (Microsoft.VisualStudio*).
    Not given: all of them.

.PARAMETER Exclude
    Applications not to update, by id or name, * allowed: e.g. an application kept at its version.

.PARAMETER IncludeUnknown
    Also the applications whose installed version winget can't tell (winget --include-unknown).

.PARAMETER AnalyzeOnly
    Only lists the updates: nothing is installed.

.PARAMETER Silent
    Asks nothing: updates all of them (or -Id), and installs winget first when it is missing.

.NOTES
    Run as administrator for the applications installed for every user. Windows 10 1809, Windows Server 2019 and
    later.
#>
[CmdletBinding()]
param(
    [string[]]$Id,

    [string[]]$Exclude,

    [switch]$IncludeUnknown,

    [switch]$AnalyzeOnly,

    [switch]$Silent
)

function Write-Stage($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Info($msg) { Write-Host "[*] $msg" -ForegroundColor Gray }
function Write-Warn($msg) { Write-Host "[!] $msg" -ForegroundColor Yellow }
function Write-Ok($msg) { Write-Host "[ok] $msg" -ForegroundColor Green }

function Read-YesNo([string]$Prompt) {
    return "$(Read-Host -Prompt "$Prompt [y/N]")".Trim() -match '^(y|yes|o|oui)$'
}

# Find-Winget and Install-Winget of Install-Winget.ps1, next to this script. Its param block sets $Silent here:
# given on, so it stays this one's.
$wingetInstaller = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'Install-Winget.ps1' } else { '' }
if ($wingetInstaller -and (Test-Path -LiteralPath $wingetInstaller -PathType Leaf)) { . $wingetInstaller -Silent:$Silent }
if (-not (Get-Command -Name Find-Winget -CommandType Function -ErrorAction SilentlyContinue)) {
    function Find-Winget {
        $command = Get-Command -Name winget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $command) { return $null }
        $text = "$(& $command.Source --version 2>$null | Select-Object -First 1)"
        if ($text -notmatch '(\d+\.\d+(\.\d+){0,2})') { return $null }
        return [pscustomobject]@{ Path = $command.Source; Version = [version]$Matches[1] }
    }
}

# What winget says, its lines read as UTF-8 (the names of applications), and its exit code. The lines it redraws
# (a progress bar, a spinner) keep their last state. -Show also writes the lines that tell something.
function Invoke-Winget([string]$Path, [string[]]$Arguments, [switch]$Show) {
    $ErrorActionPreference = 'Continue'
    $previous = $null
    try { $previous = [Console]::OutputEncoding; [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
    $lines = New-Object System.Collections.Generic.List[string]
    try {
        & $Path @Arguments 2>&1 | ForEach-Object {
            $line = ("$_" -split "`r")[-1].TrimEnd()
            $lines.Add($line)
            if ($Show -and (Test-WingetLine $line)) { Write-Host "    $line" }
        }
        $code = $LASTEXITCODE
    }
    finally {
        if ($previous) { try { [Console]::OutputEncoding = $previous } catch { } }
    }
    return [pscustomobject]@{ Lines = $lines.ToArray(); ExitCode = [int]$code }
}

# A line worth showing: not empty, not a spinner, not a progress bar (its blocks).
function Test-WingetLine([string]$Line) {
    if (-not $Line.Trim()) { return $false }
    if ($Line -match '^\s*[-\\|/]\s*$') { return $false }
    if ($Line.IndexOf([char]0x2588) -ge 0 -or $Line.IndexOf([char]0x2592) -ge 0) { return $false }
    return $true
}

# The updates of a "winget upgrade" list: each table is a header line, a line of dashes, then its rows. Its
# columns (name, id, version, available, source, in the language of Windows) start where the header's words do.
# The first table is the updates of "upgrade --all"; the ones after it, of the packages only updated when named.
function ConvertFrom-WingetTable([string[]]$Lines) {
    $packages = New-Object System.Collections.Generic.List[object]
    $table = -1
    for ($i = 1; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -notmatch '^\s*-{10,}\s*$') { continue }
        $header = $Lines[$i - 1]
        $starts = @([regex]::Matches($header, '(?<=^|\s)\S') | ForEach-Object { $_.Index })
        if ($starts.Count -lt 5) { continue }
        $table++
        # The last four columns are id, version, available and source; a title of several words goes to the name.
        $idStart = $starts[$starts.Count - 4]
        $versionStart = $starts[$starts.Count - 3]
        $availableStart = $starts[$starts.Count - 2]
        $sourceStart = $starts[$starts.Count - 1]
        for ($j = $i + 1; $j -lt $Lines.Count; $j++) {
            $row = $Lines[$j]
            # The end of the table: an empty line, the count of updates, or the header of the next table.
            if (-not $row.Trim() -or $row.Length -le $availableStart -or ($j + 1 -lt $Lines.Count -and $Lines[$j + 1] -match '^\s*-{10,}\s*$')) { break }
            $package = [pscustomobject]@{
                Name      = $row.Substring(0, $idStart).Trim()
                Id        = $row.Substring($idStart, $versionStart - $idStart).Trim()
                Version   = $row.Substring($versionStart, $availableStart - $versionStart).Trim()
                Available = $row.Substring($availableStart, [Math]::Min($row.Length, $sourceStart) - $availableStart).Trim()
                Source    = $(if ($row.Length -gt $sourceStart) { $row.Substring($sourceStart).Trim() } else { '' })
                Explicit  = $table -gt 0
            }
            # A wide character in the name (Chinese, an emoji) moves the columns: read from the end instead, a
            # version "< 2.0" being one value.
            if (-not (Test-WingetRow $package) -or $row[$idStart - 1] -notmatch '\s') {
                $words = New-Object System.Collections.Generic.List[string]
                foreach ($word in @($row.Trim() -split '\s+')) {
                    if ($words.Count -and $words[$words.Count - 1] -eq '<') { $words[$words.Count - 1] = "< $word" } else { $words.Add($word) }
                }
                if ($words.Count -lt 5) { break }
                $n = $words.Count
                $package.Source = $words[$n - 1]
                $package.Available = $words[$n - 2]
                $package.Version = $words[$n - 3]
                $package.Id = $words[$n - 4]
                $package.Name = ($words.GetRange(0, $n - 4) -join ' ')
            }
            # Not a row (a sentence after the table): the table ends there.
            if (-not (Test-WingetRow $package)) { break }
            $packages.Add($package)
        }
    }
    return $packages.ToArray()
}

# Whether a row read is an update: an id of winget (Publisher.Name) or of the Microsoft Store (9NBLGGH4NNS1), a new
# version with a digit, a source of one word.
function Test-WingetRow($Package) {
    return $Package.Id -match '^([\w+\-]+\.[\w.+\-]+|[0-9A-Z]{10,16})$' -and $Package.Available -match '\d' -and $Package.Source -notmatch '\s'
}

# Whether one of the names given (* allowed) is the application, by its id or its name.
function Test-AppMatch($Package, [string[]]$Patterns) {
    foreach ($pattern in @($Patterns | Where-Object { $_ })) {
        $pattern = "$pattern".Trim()
        if ($Package.Id -like $pattern -or $Package.Name -like $pattern) { return $true }
    }
    return $false
}

# A version winget can't tell (Unknown), and a name that ends with the new version ("wkhtmltox 0.12.6-1" for
# 0.12.6-1): that version is installed, and updating it would install it again.
function Test-NameShowsVersion($Package) {
    return "$($Package.Version)" -notmatch '\d' -and "$($Package.Available)" -match '\d' -and
        "$($Package.Name)" -match "(^|[\s_-])v?$([regex]::Escape("$($Package.Available)"))$"
}

# What winget said of a failed installer, in any language: its exit code (the line that ends with ": 1") and its log.
function Get-InstallerDetail([string[]]$Lines) {
    $code = ''
    $log = ''
    foreach ($line in @($Lines | Where-Object { $_ })) {
        if ($line -match '([A-Za-z]:\\[^"<>|*?]*?\.(log|txt))\s*$') { $log = $Matches[1] }
        elseif ($line -match ':\s*(-?\d+|0x[0-9A-Fa-f]+)\s*$') { $code = $Matches[1] }
    }
    return @(@(if ($code) { "its exit code: $code" }) + @(if ($log) { "its log: $log" })) -join ', '
}

# The programs of an application that are running, found by the name of its main program (its icon's in Programs
# and Features, else the .exe files of its folder): those of another installation of it too, e.g. VS Code installed
# for every user and for one user, whose setup refuses while either runs.
function Get-RunningApp($Package) {
    $name = "$($Package.Name)".Trim()
    # A long name, cut by winget: its beginning.
    $cut = $name -match '(\u2026|\.\.\.)$'
    $prefix = $name -replace '(\u2026|\.\.\.)$', ''
    $entries = @(Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $display = "$($_.DisplayName)"; $display -and ($display -eq $name -or ($cut -and $prefix -and $display.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase))) })
    if (-not $entries.Count) { return @() }
    $entry = @($entries | Where-Object { "$($_.DisplayVersion)" -eq "$($Package.Version)" }) + $entries | Select-Object -First 1
    $folder = "$($entry.InstallLocation)".Trim().Trim('"').TrimEnd('\')
    $programs = @()
    $icon = ("$($entry.DisplayIcon)" -replace ',\s*-?\d+\s*$', '').Trim().Trim('"')
    if ($icon -match '\.exe$') {
        $programs += [IO.Path]::GetFileNameWithoutExtension($icon)
        if (-not $folder) { $folder = Split-Path -Parent $icon }
    }
    elseif ($folder -and (Test-Path -LiteralPath $folder -PathType Container)) {
        $programs += @(Get-ChildItem -LiteralPath $folder -Filter '*.exe' -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -notmatch '^(unins|uninst|update|setup|install)' } | ForEach-Object { $_.BaseName })
    }
    $running = @()
    foreach ($program in @($programs | Select-Object -Unique)) {
        $processes = @(Get-Process -Name $program -ErrorAction SilentlyContinue)
        if (-not $processes.Count) { continue }
        $paths = @($processes | ForEach-Object { $_.Path } | Where-Object { $_ } | Select-Object -Unique)
        $other = @($paths | Where-Object { $folder -and -not $_.StartsWith("$folder\", [StringComparison]::OrdinalIgnoreCase) })
        $running += "$program.exe is running$(if ($paths.Count) { " ($(Split-Path -Parent $paths[0])$(if ($other.Count -eq $paths.Count) { ', another installation of it' }))" })"
    }
    return $running
}

# The numbers typed (1,3-5) among 1..$Count, or $null when the answer is not that.
function ConvertFrom-NumberList([string]$Text, [int]$Count) {
    $numbers = @()
    foreach ($part in @($Text -split '[,;\s]+' | Where-Object { $_ })) {
        if ($part -match '^(\d+)-(\d+)$') { $numbers += [int]$Matches[1]..[int]$Matches[2] }
        elseif ($part -match '^\d+$') { $numbers += [int]$part }
        else { return $null }
    }
    if (-not $numbers.Count -or @($numbers | Where-Object { $_ -lt 1 -or $_ -gt $Count }).Count) { return $null }
    return @($numbers | Select-Object -Unique)
}

# What winget's exit code means (its return codes: github.com/microsoft/winget-cli, doc returnCodes.md).
$script:WingetResults = @{
    '0x8A15002B' = @('UpToDate', 'no update applies to it (already up to date, or its new version is for another installer)')
    '0x8A150109' = @('Restart', 'updated, a restart finishes it')
    '0x8A15010B' = @('Restart', 'updated, the computer restarts to finish it')
    '0x8A15010A' = @('Failed', 'restart the computer, then try again')
    '0x8A150101' = @('Failed', 'the application is running: close it, then try again')
    '0x8A150103' = @('Failed', 'a file of it is in use: close the application, then try again')
    '0x8A150111' = @('Failed', 'the application is in use by another one')
    '0x8A15010F' = @('Failed', 'a policy of the organization blocks its installation')
    '0x8A15003A' = @('Failed', 'blocked by a Group Policy')
    '0x8A15001B' = @('Failed', 'the Microsoft Store is blocked by a policy')
    '0x8A15001C' = @('Failed', 'this Microsoft Store application is blocked by a policy')
    '0x8A150011' = @('Failed', "its publisher changed the installer since winget's catalog was updated, and winget does not let an administrator install it then: try again later (usually within a day), or let the application update itself")
    '0x8A150110' = @('Failed', 'a package it needs (a dependency) could not be installed')
    '0x8A150006' = @('Failed', 'its installer failed')
    '0x8A150105' = @('Failed', 'the disk is full')
    '0x8A150107' = @('Failed', 'no network')
    '0x8A150008' = @('Failed', 'its download failed')
    '0x8A15010E' = @('UpToDate', 'a newer version is already installed')
    '0x8A15004F' = @('UpToDate', 'the update is not newer than the version installed')
    '0x8A150068' = @('Skipped', 'pinned (winget pin): left as it is')
    '0x8A150050' = @('Failed', 'its installed version is unknown: run again with -IncludeUnknown')
    '0x8A150010' = @('Failed', 'none of its installers applies to this computer')
    '0x8A15010C' = @('Failed', 'cancelled')
}

function Update-WingetApps {
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Warn 'Not run as administrator: the applications installed for every user may ask for it, or fail.'
    }

    # ---- winget ----
    Write-Stage 'winget'
    $winget = Find-Winget
    if (-not $winget) {
        Write-Warn 'winget is not on this computer.'
        $install = if ($AnalyzeOnly) { $false } elseif ($Silent) { $true } else { Read-YesNo 'Install it now with Install-Winget.ps1 (from GitHub, about 300 MB)?' }
        if ($install -and (Get-Command -Name Install-Winget -CommandType Function -ErrorAction SilentlyContinue)) {
            if ([int][Net.ServicePointManager]::SecurityProtocol -ne 0) {
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            }
            [void](Install-Winget)
            $winget = Find-Winget
        }
        if (-not $winget) { throw 'winget is not available here: install it with Install-Winget.ps1 (a tool of the Script Manager), then run this again.' }
    }
    Write-Info "winget $($winget.Version) ($($winget.Path))."
    # --disable-interactivity came with winget 1.4.
    $quiet = @(if ($winget.Version -ge [version]'1.4') { '--disable-interactivity' })

    # ---- The updates ----
    Write-Stage 'Updates available'
    $list = Invoke-Winget -Path $winget.Path -Arguments (@('upgrade', '--accept-source-agreements') + @(if ($IncludeUnknown) { '--include-unknown' }) + $quiet)
    $all = @(ConvertFrom-WingetTable $list.Lines)
    if (-not $all.Count) {
        $said = @($list.Lines | Where-Object { Test-WingetLine $_ }) | Select-Object -Last 1
        Write-Ok "No update: $(if ($said) { $said } else { 'every application winget knows is up to date' })"
        return 0
    }

    $chosen = @(if ($Id) { $all | Where-Object { Test-AppMatch $_ $Id } } else { $all | Where-Object { -not $_.Explicit -and -not (Test-NameShowsVersion $_) } })
    if ($Exclude) { $chosen = @($chosen | Where-Object { -not (Test-AppMatch $_ $Exclude) }) }
    for ($i = 0; $i -lt $all.Count; $i++) {
        $package = $all[$i]
        $why = @()
        if ($package.Explicit) { $why += 'updated only when named' }
        elseif (-not $Id -and (Test-NameShowsVersion $package)) { $why += "its name says $($package.Available) is installed: updated only when named" }
        if ($Exclude -and (Test-AppMatch $package $Exclude)) { $why += 'excluded' }
        elseif (-not $why.Count -and $chosen -notcontains $package) { $why += 'not asked for' }
        $line = "  [$($i + 1)] $($package.Name)  $($package.Id)  $($package.Version) -> $($package.Available)$(if ($package.Source) { "  ($($package.Source))" })$(if ($why) { "  - $($why -join ', ')" })"
        if ($why) { Write-Info $line } else { Write-Host $line }
    }
    foreach ($pattern in @($Id | Where-Object { $_ })) {
        if (-not @($all | Where-Object { Test-AppMatch $_ @($pattern) }).Count) {
            Write-Info "No update for $pattern (up to date, not installed, or not from a source winget knows)."
        }
    }
    if ($AnalyzeOnly) {
        Write-Info "$($chosen.Count) of $($all.Count) updates would be installed (-AnalyzeOnly: none is)."
        return 0
    }
    if (-not $Id -and -not $Silent) {
        while ($true) {
            $answer = "$(Read-Host -Prompt "Update the $($chosen.Count) above (Enter), or their numbers (1,3-5), N to stop")".Trim()
            if (-not $answer) { break }
            if ($answer -match '^(n|no|non)$') { Write-Info 'Nothing updated.'; return 0 }
            $numbers = ConvertFrom-NumberList $answer $all.Count
            if ($numbers) { $chosen = @($numbers | ForEach-Object { $all[$_ - 1] }); break }
            Write-Warn "Numbers between 1 and $($all.Count), e.g. 1,3-5."
        }
    }
    if (-not $chosen.Count) {
        Write-Info 'Nothing to update.'
        return 0
    }

    # ---- Each update ----
    $results = @()
    for ($i = 0; $i -lt $chosen.Count; $i++) {
        $package = $chosen[$i]
        Write-Stage "[$($i + 1)/$($chosen.Count)] $($package.Name) $($package.Version) -> $($package.Available)"
        $arguments = @('upgrade', '--id', $package.Id, '--exact', '--silent', '--accept-package-agreements', '--accept-source-agreements')
        if ($package.Source) { $arguments += @('--source', $package.Source) }
        if ($IncludeUnknown) { $arguments += '--include-unknown' }
        $run = Invoke-Winget -Path $winget.Path -Arguments ($arguments + $quiet) -Show
        $hex = '0x{0:X8}' -f $run.ExitCode
        $known = if ($run.ExitCode -eq 0) { @('Updated', 'updated') } elseif ($script:WingetResults.ContainsKey($hex)) { $script:WingetResults[$hex] } else { $null }
        if (-not $known) {
            $known = @('Failed', "winget ended with $hex")
        }
        $text = $known[1]
        # Updated, but the application runs the old version until it starts again (Teams).
        if ($known[0] -eq 'Updated' -and @($run.Lines | Where-Object { $_ -match 'Restart the application' }).Count) {
            $text = 'updated; restart the application to finish'
        }
        # A failure: with what winget said about it (the installer's own error code...).
        if ($known[0] -eq 'Failed') {
            $detail = if ($hex -eq '0x8A150006') { Get-InstallerDetail @($run.Lines | Where-Object { Test-WingetLine $_ }) } else { '' }
            if ($detail) { $text = "$text ($detail)" }
            else {
                $said = @($run.Lines | Where-Object { (Test-WingetLine $_) -and $_ -match 'fail|error|cannot|denied|mismatch|not match|not found' }) | Select-Object -Last 1
                if ($said) { $text = "$text (winget: $($said.Trim()))" }
            }
            # The usual reason an installer fails: the application runs, maybe another installation of it.
            if ($hex -in '0x8A150006', '0x8A150101', '0x8A150103', '0x8A150111') {
                $running = @(Get-RunningApp $package)
                if ($running.Count) { $text = "$text. $($running -join '; '): close it, then run this again" }
            }
        }
        $result = [pscustomobject]@{ Package = $package; Outcome = $known[0]; Text = $text; Code = $hex }
        $results += $result
        switch ($result.Outcome) {
            'Failed' { Write-Warn "$($package.Name): $($result.Text) ($hex)." }
            'Restart' { Write-Ok "$($package.Name): $($result.Text)." }
            default { Write-Ok "$($package.Name): $($result.Text)." }
        }
    }

    # ---- Summary ----
    Write-Stage 'Summary'
    $updated = @($results | Where-Object { $_.Outcome -in 'Updated', 'Restart' })
    $failed = @($results | Where-Object { $_.Outcome -eq 'Failed' })
    Write-Info "$($updated.Count) updated, $(@($results | Where-Object { $_.Outcome -in 'UpToDate', 'Skipped' }).Count) left as they are, $($failed.Count) failed."
    foreach ($result in $failed) { Write-Warn "$($result.Package.Name) ($($result.Package.Id)): $($result.Text) ($($result.Code))." }
    if (@($results | Where-Object { $_.Outcome -eq 'Restart' }).Count) {
        Write-Warn "A restart finishes some updates: $(@($results | Where-Object { $_.Outcome -eq 'Restart' } | ForEach-Object { $_.Package.Name }) -join ', ')."
    }
    if ($failed.Count) { return 1 }
    return 0
}

# Not -Silent, and someone at this computer: the log of this run opens in Notepad when it ends.
function Open-ToolLog([string]$Path) {
    if ($Silent -or -not [Environment]::UserInteractive -or -not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    try { Start-Process -FilePath (Join-Path $env:windir 'notepad.exe') -ArgumentList "`"$Path`"" } catch { }
}

if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    $logs = Join-Path $env:ProgramData 'MOSE\Winget-Updates'
    $logFile = Join-Path $logs "Update-WingetApps_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
    $transcript = $false
    try {
        New-Item -ItemType Directory -Path $logs -Force | Out-Null
        Start-Transcript -LiteralPath $logFile | Out-Null
        $transcript = $true
    }
    catch { }
    $exitCode = 1
    try {
        $exitCode = [int](@(Update-WingetApps) | Select-Object -Last 1)
    }
    catch {
        Write-Warn $_.Exception.Message
        $exitCode = 1
    }
    finally {
        if ($transcript) { try { Stop-Transcript | Out-Null } catch { } }
    }
    if ($transcript) { Open-ToolLog $logFile }
    exit $exitCode
}
