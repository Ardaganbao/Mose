<#
.SYNOPSIS
    Updates Veeam Backup & Replication on this server: the newest patch or release, downloaded from Veeam, checked
    against the hash Veeam publishes, then installed without a question from the setup.

.DESCRIPTION
    Run it on the Veeam backup server, as an administrator.
    1. The build installed here, and the newest one in Veeam's list of builds (KB2680): of the same major version by
       default (12.3.2.4854 -> 12.3.2.4934). A new major version (12 -> 13) is an upgrade: only with -TargetVersion.
    2. The file, from the release's KB (KB4696, KB4738...): the patch (.exe) when this server is on the same line
       (12.3.2.x), else the full ISO (about 20 GB for Veeam 13).
    3. Checks: free space, Veeam jobs running (the ISO's setup refuses to install then), a restart Windows waits for, Enterprise Manager on this server.
    4. A configuration backup (the Configuration Backup job of Veeam), to restore the server's configuration if needed.
    5. The download from download2.veeam.com, which resumes where it stopped, and its hash (SHA-256).
    6. The installation, silent: the patch with /silent /noreboot, the ISO with Veeam.Silent.Install.exe and an
       upgrade answer file. Both accept Veeam's license agreements, as the setup wizard asks, and upgrade the
       components of the backup infrastructure (VBR_AUTO_UPGRADE=1).
    7. The build installed after it. The server is never restarted: the script says when it must be.
    Without internet on the server: the script names the file to download; give it with -IsoPath.
    When the installation fails, the script says why, from what the setup left on the server (see -Diagnose).
    Logs: C:\ProgramData\MOSE\Update-Veeam.

.PARAMETER TargetVersion
    latest (default): the newest build of the major version installed. newest: the newest release, a new major
    version included (an upgrade: read its release notes first). Or a build, e.g. 13.2.0.193.

.PARAMETER IsoPath
    A Veeam ISO or patch .exe already downloaded, installed instead of downloading one. Its hash is checked when
    Veeam's KB lists it.

.PARAMETER DownloadFolder
    Where the file is downloaded (default C:\ProgramData\MOSE\Update-Veeam).

.PARAMETER LicenseFile
    A Veeam license file to install with an ISO upgrade, when the new version needs a new license.

.PARAMETER AnalyzeOnly
    Only what would be installed and the checks: nothing is downloaded or installed.

.PARAMETER Diagnose
    Why the last installation failed: Veeam's result file, the errors in the setup's logs, the Veeam services,
    PowerShell 7 and Windows' events. Nothing is downloaded, installed or changed, except PowerShell 7 when it does
    not start and its repair is accepted after the diagnosis (see -RepairPowerShell; not asked with -Silent). Shown,
    and written with the setup's logs to a zip file in C:\ProgramData\MOSE\Update-Veeam. Done by itself after an
    installation that failed.

.PARAMETER RepairPowerShell
    Repairs PowerShell 7, which the Veeam PowerShell module of Veeam 13 needs, when it does not start (a file of it
    missing or damaged, e.g. Newtonsoft.Json.dll): Windows Installer puts its files back (msiexec /fa), else the MSI
    of the same version is downloaded from GitHub (PowerShell/PowerShell), its Microsoft signature checked, and
    installed over it. Only that is done (with -Diagnose: after the diagnosis), without a question. Without it, the
    repair is offered by -Diagnose and before an update of Veeam 13 (not with -Silent).

.PARAMETER SkipConfigurationBackup
    No configuration backup before the installation.

.PARAMETER KeepDownload
    Keeps the downloaded file after a successful installation (it is deleted by default).

.PARAMETER DisableJobs
    Right before the installation, disables the Veeam jobs that are enabled (backup, replication, backup copy, agent,
    tape, SureBackup, plug-in, CDP), waits for the running ones to end (then stops them, see -JobWaitMinutes),
    installs, then enables the same jobs again, also when the installation fails. The jobs it disables are written
    first to C:\ProgramData\MOSE\Update-Veeam\disabled-jobs.json: a run that stops halfway leaves them disabled, and
    the next run of this script enables them again. Without it, the script offers it when jobs are running (not with
    -Silent). Needs the Veeam PowerShell module (PowerShell 7 for Veeam 13), which enables them again.

.PARAMETER JobWaitMinutes
    With -DisableJobs: how long the running jobs may take to end before they are stopped (default 30; 0 stops them
    at once). Without -Silent, the script asks before stopping them.

.PARAMETER Force
    Goes on when Veeam jobs are running, when Windows waits for a restart, or when Enterprise Manager is on this
    server. The setup of an ISO still refuses to install while a job runs or a restart is pending.

.PARAMETER Silent
    Asks nothing: installs the newest build of the major version installed (or -TargetVersion) when every check
    passes and the configuration backup succeeded (unless -SkipConfigurationBackup). It stops instead when Veeam jobs
    are running, Windows waits for a restart, or Enterprise Manager is on this server, unless -Force. For the Script
    Manager's Silent tick box, a remote session or a scheduled task under an administrator's account.

.NOTES
    Run as Administrator on the Veeam backup server.
#>
[CmdletBinding()]
param(
    [string]$TargetVersion = 'latest',

    [string]$IsoPath,

    [string]$DownloadFolder = (Join-Path $env:ProgramData 'MOSE\Update-Veeam'),

    [string]$LicenseFile,

    [switch]$AnalyzeOnly,

    [switch]$Diagnose,

    [switch]$RepairPowerShell,

    [switch]$SkipConfigurationBackup,

    [switch]$KeepDownload,

    [switch]$DisableJobs,

    [ValidateRange(0, 1440)]
    [int]$JobWaitMinutes = 30,

    [switch]$Force,

    [switch]$Silent
)

# -DisableJobs, or accepted when asked: the jobs are disabled for the installation, then enabled again.
$script:HandleJobs = [bool]$DisableJobs
$script:JobsDisabled = $false
# Set by the diagnosis: PowerShell 7 does not work, and Veeam needs it.
$script:PowerShell7Broken = $false

function Write-Stage($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Info($msg) { Write-Host "[*] $msg" -ForegroundColor Gray }
function Write-Warn($msg) { Write-Host "[!] $msg" -ForegroundColor Yellow }
function Write-Ok($msg) { Write-Host "[ok] $msg" -ForegroundColor Green }

function Format-Elapsed([datetime]$Start) { return '{0:hh\:mm\:ss}' -f ((Get-Date) - $Start) }

function Format-Size([double]$Bytes) {
    if ([math]::Abs($Bytes) -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    return '{0:N0} MB' -f ($Bytes / 1MB)
}

function Read-YesNo([string]$Prompt) {
    return "$(Read-Host -Prompt "$Prompt [y/N]")".Trim() -match '^(y|yes|o|oui)$'
}

# A question, or with -Silent the answer no unless -Force: returns whether to go on.
function Confirm-GoOn([string]$Prompt) {
    if ($Force) { Write-Info 'Going on (-Force).'; return $true }
    if ($Silent) { return $false }
    return Read-YesNo $Prompt
}

# The free space of the drive of a folder.
function Get-FreeSpace([string]$Folder) {
    $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Folder))
    return [double](New-Object IO.DriveInfo($root)).AvailableFreeSpace
}

# Why Windows waits for a restart: Veeam's setup does not start then (its error 11).
function Get-PendingRestart {
    $reasons = @()
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $reasons += 'Windows updates (Component Based Servicing)' }
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $reasons += 'Windows Update' }
    return $reasons
}

# The Veeam products in Programs and Features.
function Get-VeeamProducts {
    return @(Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { "$($_.DisplayName)" -match '^Veeam' } | ForEach-Object { [pscustomobject]@{ Name = "$($_.DisplayName)"; Version = "$($_.DisplayVersion)" } })
}

# Starts a pwsh.exe once: the version it gives, or the Problem when it does not start.
function Test-PowerShell7Start([string]$Path) {
    # What a damaged one writes as errors is read here, and must not stop this.
    $ErrorActionPreference = 'Continue'
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return [pscustomobject]@{ Version = $null; Problem = 'is missing' } }
    $text = ''
    try { $text = @(& $Path -NoProfile -NonInteractive -Command '$PSVersionTable.PSVersion.ToString()' 2>&1 | ForEach-Object { "$_" }) -join "`n" }
    catch { $text = $_.Exception.Message }
    if ($text -match '(?m)^\s*(\d+\.\d+\.\d+)(-\S+)?\s*$') { return [pscustomobject]@{ Version = [version]$Matches[1]; Problem = '' } }
    if ($text -match "Could not load file or assembly '([^',]+)") { return [pscustomobject]@{ Version = $null; Problem = "crashes as it starts, its file $($Matches[1]).dll is missing or damaged" } }
    return [pscustomobject]@{ Version = $null; Problem = 'does not start' }
}

# A PowerShell 7 that works, for Veeam 13's module. Each one found is started once before it is used: an installation
# can be damaged (one of its files missing) and crash as it starts. Throws with the reason when none works.
function Find-PowerShell7([version]$Required) {
    $found = @(@(Get-Command -Name 'pwsh.exe' -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source }) + (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe') |
        Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -Unique)
    if ($found.Count -eq 0) { throw "The Veeam PowerShell module needs PowerShell $Required, which is not installed here." }
    $problems = @()
    foreach ($path in $found) {
        $start = Test-PowerShell7Start $path
        if ($start.Version) {
            if ($start.Version -ge $Required) { return $path }
            $problems += "$path is PowerShell $($start.Version), and $Required or later is needed"
        }
        else { $problems += "$path $($start.Problem)" }
    }
    throw "The Veeam PowerShell module needs PowerShell 7, which does not work here: $($problems -join '; ').$(if (-not $RepairPowerShell) { ' .\Update-Veeam.ps1 -RepairPowerShell repairs it.' })"
}

# The PowerShell 7 installed with its MSI (Programs and Features): name, version, product code, folder, pwsh.exe, and
# the MSI to download for it (x64, x86 or arm64).
function Get-PowerShell7Install {
    $views = @(
        @{ Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'; Root = $env:ProgramFiles; Arch = $(if ("$env:PROCESSOR_ARCHITEW6432$env:PROCESSOR_ARCHITECTURE" -match 'ARM64') { 'arm64' } else { 'x64' }) },
        @{ Key = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'; Root = ${env:ProgramFiles(x86)}; Arch = 'x86' }
    )
    foreach ($view in $views) {
        foreach ($entry in @(Get-ItemProperty -Path $view.Key -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -match '^PowerShell 7' })) {
            $folder = "$($entry.InstallLocation)".Trim().TrimEnd('\')
            if (-not $folder) { $folder = Join-Path $view.Root "PowerShell\$(if ("$($entry.DisplayName)" -match 'preview') { '7-preview' } else { '7' })" }
            [pscustomobject]@{
                Name        = "$($entry.DisplayName)"
                Version     = $(if ("$($entry.DisplayVersion)" -match '^(\d+\.\d+\.\d+)') { $Matches[1] } else { '' })
                ProductCode = $(if ("$($entry.PSChildName)" -match '^\{[0-9A-Fa-f-]{36}\}$') { "$($entry.PSChildName)" } else { '' })
                Folder      = $folder
                Exe         = (Join-Path $folder 'pwsh.exe')
                Arch        = $view.Arch
            }
        }
    }
}

# The files of a PowerShell 7 folder that it needs to start and that are not there: those its pwsh.deps.json lists
# (the .NET assemblies it loads, Newtonsoft.Json.dll among them) and a few it cannot start without.
function Get-PowerShell7MissingFiles([string]$Folder) {
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { return @('the whole folder') }
    $names = @('pwsh.dll', 'pwsh.deps.json', 'hostfxr.dll', 'hostpolicy.dll', 'coreclr.dll', 'System.Management.Automation.dll', 'Newtonsoft.Json.dll')
    try {
        $deps = [IO.File]::ReadAllText((Join-Path $Folder 'pwsh.deps.json')) | ConvertFrom-Json
        foreach ($target in @($deps.targets.PSObject.Properties)) {
            foreach ($library in @($target.Value.PSObject.Properties)) {
                foreach ($kind in 'runtime', 'native') {
                    $assets = $library.Value.$kind
                    if ($assets) { $names += @($assets.PSObject.Properties | ForEach-Object { Split-Path -Leaf $_.Name }) }
                }
            }
        }
    }
    catch { }
    $present = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in @(Get-ChildItem -LiteralPath $Folder -File -Recurse -ErrorAction SilentlyContinue)) { [void]$present.Add($file.Name) }
    return @($names | Select-Object -Unique | Where-Object { -not $present.Contains($_) })
}

# What Microsoft Defender removed from a folder: when, the threat, the file.
function Get-DefenderRemovals([string]$Folder) {
    try {
        $threats = @{}
        foreach ($threat in @(Get-MpThreat -ErrorAction Stop)) { $threats["$($threat.ThreatID)"] = "$($threat.ThreatName)" }
        foreach ($detection in @(Get-MpThreatDetection -ErrorAction Stop)) {
            foreach ($resource in @($detection.Resources)) {
                if ("$resource".IndexOf("$($Folder.TrimEnd('\'))\", [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    "$($detection.InitialDetectionTime), $($threats["$($detection.ThreatID)"]): $("$resource" -replace '^\w+:_', '')"
                }
            }
        }
    }
    catch { }
}

# What is wrong with a PowerShell 7 installation, as lines: whether it starts, its files missing, what Defender removed.
function Get-PowerShell7Details([object]$Install) {
    $start = Test-PowerShell7Start $Install.Exe
    "$($Install.Name) $($Install.Version) in $($Install.Folder)$(if (-not $Install.ProductCode) { ' (not installed with its MSI)' }): $(if ($start.Version) { "starts, $($start.Version)" } else { $start.Problem })"
    $missing = @(Get-PowerShell7MissingFiles $Install.Folder)
    if ($missing.Count) { "  $($missing.Count) of its files missing: $(@($missing | Select-Object -First 10) -join ', ')$(if ($missing.Count -gt 10) { '...' })" }
    foreach ($removal in @(Get-DefenderRemovals $Install.Folder)) { "  Microsoft Defender removed: $removal" }
}

# Runs msiexec and waits for it: its exit code.
function Invoke-Msiexec([string[]]$Arguments) {
    return (Start-Process -FilePath (Join-Path $env:windir 'System32\msiexec.exe') -ArgumentList $Arguments -Wait -PassThru).ExitCode
}
$script:MsiErrors = @{
    1603 = 'a fatal error during the installation (see its log)'
    1605 = 'it is not installed any more'
    1612 = "the copy of its MSI that Windows keeps is gone"
    1618 = 'another installation is running: try again once it has ended'
}
function Get-MsiMeaning($Code) {
    if ($null -ne $Code -and $script:MsiErrors.ContainsKey([int]$Code)) { return ", $($script:MsiErrors[[int]$Code])" }
    return ''
}

# Repairs a PowerShell 7 installed with its MSI. Windows Installer puts its files back from the copy of the MSI it keeps
# (msiexec /fa); when that fails, the MSI of the same version is downloaded from GitHub (PowerShell/PowerShell), its
# Microsoft signature checked, and installed over it. Returns $true when it starts afterwards.
function Repair-PowerShell7([string]$LogFolder, [object]$Install) {
    Write-Stage "Repairing $($Install.Name) $($Install.Version) ($($Install.Folder))"
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    if ($Install.ProductCode) {
        $log = Join-Path $LogFolder "PowerShell7-repair_$stamp.log"
        Write-Info "Windows Installer puts its files back (msiexec /fa $($Install.ProductCode)). Its log: $log"
        $code = Invoke-Msiexec @('/fa', $Install.ProductCode, '/qn', '/norestart', '/l*v', "`"$log`"")
        $start = Test-PowerShell7Start $Install.Exe
        if ($start.Version) {
            Write-Ok "Repaired: PowerShell $($start.Version) starts again.$(if ($code -eq 3010) { ' Windows Installer asks for a restart.' })"
            return $true
        }
        Write-Warn "Not repaired by Windows Installer: exit code $code$(Get-MsiMeaning $code); pwsh.exe $($start.Problem)."
    }
    if (-not $Install.Version) {
        Write-Warn "Its version is not known: install PowerShell 7.4 again from https://github.com/PowerShell/PowerShell/releases"
        return $false
    }

    # The MSI of the same version, from GitHub.
    $msiName = "PowerShell-$($Install.Version)-win-$($Install.Arch).msi"
    $url = "https://github.com/PowerShell/PowerShell/releases/download/v$($Install.Version)/$msiName"
    $msi = Join-Path $DownloadFolder $msiName
    if (-not (Test-Path -LiteralPath $msi -PathType Leaf)) {
        Write-Info "Downloading $url"
        $size = [long]0
        try { $size = Get-RemoteSize $url }
        catch {
            $webError = $_.Exception
            while ($webError -and -not ($webError -is [Net.WebException])) { $webError = $webError.InnerException }
            if ($webError -and $webError.Response -and [int]$webError.Response.StatusCode -eq 404) {
                Write-Warn "GitHub has no $msiName. Install PowerShell 7.4 again from https://github.com/PowerShell/PowerShell/releases"
                return $false
            }
        }
        try { Save-VeeamDownload -Url $url -Path $msi -Size $size }
        catch {
            Write-Warn "$($_.Exception.Message) Without Internet here: download $msiName elsewhere, put it in $DownloadFolder, then run this again."
            return $false
        }
    }
    else { Write-Info "Using $msi, already here." }
    $signature = Get-AuthenticodeSignature -LiteralPath $msi
    if ("$($signature.Status)" -ne 'Valid' -or "$($signature.SignerCertificate.Subject)" -notmatch 'O=Microsoft Corporation') {
        Remove-Item -LiteralPath $msi -Force -ErrorAction SilentlyContinue
        Write-Warn "$msiName is not signed by Microsoft (signature: $($signature.Status)): deleted, nothing installed."
        return $false
    }
    Write-Ok "$msiName is signed by Microsoft."
    $log = Join-Path $LogFolder "PowerShell7-reinstall_$stamp.log"
    $arguments = @('/i', "`"$msi`"")
    # Installed with its MSI: every file put back, and Windows' copy of the MSI replaced by this one.
    if ($Install.ProductCode) { $arguments += 'REINSTALL=ALL', 'REINSTALLMODE=vamus' }
    $arguments += '/qn', '/norestart', '/l*v', "`"$log`""
    Write-Info "Installing it over the damaged one (msiexec $($arguments[0]) $msiName$(if ($Install.ProductCode) { ' REINSTALL=ALL' })). Its log: $log"
    $code = Invoke-Msiexec $arguments
    $start = Test-PowerShell7Start $Install.Exe
    if ($start.Version) {
        Write-Ok "Repaired: PowerShell $($start.Version) starts again.$(if ($code -eq 3010) { ' Windows Installer asks for a restart.' })"
        Remove-Item -LiteralPath $msi -Force -ErrorAction SilentlyContinue
        return $true
    }
    Write-Warn "Still damaged: msiexec ended with $code$(Get-MsiMeaning $code); pwsh.exe $($start.Problem). See $log"
    return $false
}

# PowerShell 7 does not work: its MSI installations that do not start, repaired, asked first unless -RepairPowerShell.
# Returns $true when a PowerShell 7 works afterwards.
function Invoke-PowerShell7Repair([string]$LogFolder) {
    $broken = @(Get-PowerShell7Install | Where-Object { -not (Test-PowerShell7Start $_.Exe).Version })
    if ($broken.Count -eq 0) {
        Write-Info 'No PowerShell 7 installed with its MSI to repair here: install PowerShell 7.4, the version Veeam 13 needs, from https://github.com/PowerShell/PowerShell/releases (PowerShell-7.4.x-win-x64.msi).'
        return $false
    }
    $names = @($broken | ForEach-Object { "$($_.Name) $($_.Version)" }) -join ', '
    if (-not $RepairPowerShell -and -not (Read-YesNo "Repair $names now (Windows Installer puts its files back, else its MSI is downloaded from GitHub)?")) {
        Write-Info 'Not repaired. .\Update-Veeam.ps1 -RepairPowerShell repairs it.'
        return $false
    }
    foreach ($install in $broken) { [void](Repair-PowerShell7 -LogFolder $LogFolder -Install $install) }
    try {
        Write-Ok "PowerShell 7 works now: $(Find-PowerShell7 -Required ([version]'7.0'))"
        foreach ($install in $broken) {
            if (@(Get-DefenderRemovals $install.Folder).Count) { Write-Warn "Microsoft Defender had removed files of $($install.Name): if it removes them again, restore them in Windows Security (Protection history) and ask why it flags them." }
        }
        return $true
    }
    catch {
        Write-Warn "PowerShell 7 still does not work. Install it again from https://github.com/PowerShell/PowerShell/releases (7.4, the version Veeam 13 needs), or read the msiexec logs in $LogFolder."
        return $false
    }
}

# Whether PowerShell 7 works, for Veeam 13's module. When it does not: what is wrong with it, and its repair (asked
# first unless -RepairPowerShell; with -Silent or -AnalyzeOnly only said). Returns $true when it works.
function Confirm-PowerShell7([string]$LogFolder) {
    try { Write-Ok "PowerShell 7 works: $(Find-PowerShell7 -Required ([version]'7.0'))"; return $true }
    catch { Write-Warn $_.Exception.Message }
    foreach ($install in @(Get-PowerShell7Install)) { foreach ($line in @(Get-PowerShell7Details $install)) { Write-Info $line } }
    if (-not $RepairPowerShell -and ($Silent -or $AnalyzeOnly)) { return $false }
    return Invoke-PowerShell7Repair -LogFolder $LogFolder
}

# The Veeam PowerShell module's manifest, and the PowerShell it needs: PowerShell 7 for Veeam 13.
function Get-VeeamModuleHost {
    $candidates = @(Get-Module -ListAvailable -Name 'Veeam.Backup.PowerShell' -ErrorAction SilentlyContinue | ForEach-Object { $_.Path })
    $candidates += Join-Path $env:ProgramFiles 'Veeam\Backup and Replication\Console\Veeam.Backup.PowerShell\Veeam.Backup.PowerShell.psd1'
    foreach ($manifest in @($candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -Unique)) {
        $required = $null
        try { $required = [version](Import-PowerShellDataFile -LiteralPath $manifest).PowerShellVersion } catch { }
        $exe = Join-Path $PSHOME 'powershell.exe'
        if ($required -and $required.Major -ge 6) {
            $exe = Find-PowerShell7 -Required $required
        }
        return [pscustomobject]@{ Manifest = $manifest; Exe = $exe }
    }
    return $null
}

# Runs a script block's text through the Veeam PowerShell module, connected to this server, in its own process
# (PowerShell 7 for Veeam 13). Returns the lines it writes.
function Invoke-VeeamModule([string]$LogFolder, [string]$Name, [string]$Body) {
    $module = Get-VeeamModuleHost
    if (-not $module) { throw 'The Veeam PowerShell module is not on this server.' }
    $script = @"
param([string]`$Manifest)
`$ErrorActionPreference = 'Stop'
Import-Module `$Manifest -WarningAction SilentlyContinue
`$connect = @{ Server = 'localhost' }
if ((Get-Command Connect-VBRServer).Parameters.ContainsKey('ForceAcceptTlsCertificate')) { `$connect.ForceAcceptTlsCertificate = `$true }
Connect-VBRServer @connect
try {
$Body
}
finally {
    Disconnect-VBRServer -ErrorAction SilentlyContinue
}
"@
    $file = Join-Path $LogFolder "$($Name)_$(Get-Date -Format 'yyyyMMdd_HHmmss').ps1"
    Set-Content -LiteralPath $file -Value $script -Encoding UTF8
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        return @(& $module.Exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $file -Manifest $module.Manifest 2>&1 | ForEach-Object { "$_" })
    }
    finally {
        $ErrorActionPreference = $previous
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    }
}

# Runs the Configuration Backup job of Veeam and waits for it. Returns Result (Success, Warning, Failed...) and Lines.
function Invoke-ConfigurationBackup([string]$LogFolder) {
    $lines = @(Invoke-VeeamModule -LogFolder $LogFolder -Name 'ConfigurationBackup' -Body @'
    $job = Get-VBRConfigurationBackupJob
    if (-not $job) { throw 'This server has no Configuration Backup job.' }
    $session = Start-VBRConfigurationBackupJob
    $result = "$($session.Result)"
    if (-not $result) { $result = "$((Get-VBRConfigurationBackupJob).LastResult)" }
    "MOSE-RESULT:$result"
'@)
    $result = @($lines | Where-Object { $_ -match '^MOSE-RESULT:' } | ForEach-Object { $_ -replace '^MOSE-RESULT:', '' }) | Select-Object -Last 1
    return [pscustomobject]@{ Result = "$result"; Lines = @($lines | Where-Object { $_ -notmatch '^MOSE-RESULT:' -and $_.Trim() }) }
}

# The Veeam jobs running now: the names of the sessions not ended, read through the Veeam module, and else (a module
# that does not work, or a kind of job it does not list) the number of job processes. Empty when none runs.
function Get-VeeamRunningJobs([string]$LogFolder) {
    $names = @()
    try {
        $lines = @(Invoke-VeeamModule -LogFolder $LogFolder -Name 'RunningJobs' -Body @'
    $state = (Get-Command Get-VBRBackupSession).Parameters['State']
    $sessions = if ($state) {
        $type = $state.ParameterType
        if ($type.IsArray) { $type = $type.GetElementType() }
        foreach ($name in @([Enum]::GetNames($type) | Where-Object { $_ -ne 'Stopped' })) { Get-VBRBackupSession -State $name }
    }
    else { Get-VBRBackupSession | Where-Object { "$($_.State)" -ne 'Stopped' } }
    # Agent, tape and SureBackup jobs have their own cmdlets.
    $others = foreach ($command in 'Get-VBRComputerBackupJobSession', 'Get-VBRTapeBackupSession', 'Get-VBRSureBackupSession') {
        if (Get-Command $command -ErrorAction SilentlyContinue) {
            try { & $command | Where-Object { "$($_.State)" -and "$($_.State)" -ne 'Stopped' } } catch { }
        }
    }
    foreach ($session in @($sessions) + @($others)) {
        if (-not $session) { continue }
        $name = if ($session.JobName) { $session.JobName } else { $session.Name }
        "MOSE-JOB:$name ($($session.State))"
    }
    'MOSE-END'
'@)
        $names = @($lines | Where-Object { $_ -match '^MOSE-JOB:' } | ForEach-Object { $_ -replace '^MOSE-JOB:', '' } | Select-Object -Unique)
        if ($lines -notcontains 'MOSE-END') { Write-Info "The running jobs could not be read through the Veeam module: $(@($lines | Where-Object { $_ -notmatch '^MOSE-' -and $_.Trim() }) | Select-Object -First 1)" }
    }
    catch { Write-Info "The running jobs could not be read through the Veeam module: $($_.Exception.Message)" }
    if ($names.Count -gt 0) { return $names }
    $processes = @(Get-Process -Name 'Veeam.Backup.Manager' -ErrorAction SilentlyContinue)
    if ($processes.Count -gt 0) { return @("$($processes.Count) job process(es), Veeam.Backup.Manager") }
    return @()
}

$script:JobsAdvice = "In the Veeam console: disable every job (backup copy jobs too), let the running ones end or stop them, install, then enable the same jobs again."

# Whether the installation can go on as far as the jobs are concerned. While some run: -Force goes on, -Silent stops,
# else the script looks again each time it is asked to.
function Confirm-NoVeeamJob([string]$LogFolder, [string]$Kind) {
    while ($true) {
        $running = @(Get-VeeamRunningJobs -LogFolder $LogFolder)
        if ($running.Count -eq 0) { Write-Ok 'No Veeam job is running.'; return $true }
        Write-Warn "Veeam jobs are running: $($running -join ', ')."
        Write-Warn "$(if ($Kind -eq 'Iso') { "Veeam's setup refuses to install while a job runs." } else { 'The patch needs the Veeam services stopped: let the jobs end first.' }) $script:JobsAdvice"
        if ($AnalyzeOnly) { return $true }
        if ($Force) { Write-Info 'Going on (-Force).'; return $true }
        if ($Silent) { return $false }
        if (-not (Read-YesNo 'Look at the jobs again (y once none runs, N to stop here)?')) { return $false }
    }
}

# ---- The jobs disabled for the installation, then enabled again (-DisableJobs) ----

# The kinds of Veeam jobs and their cmdlets: kind, Get, Disable, Enable, Stop. The specific ones first: Get-VBRJob
# lists some of them too, and each job is kept under the first kind that lists it.
$script:VeeamJobKinds = @'
$kinds = @(
    @('Backup copy', 'Get-VBRBackupCopyJob', 'Disable-VBRBackupCopyJob', 'Enable-VBRBackupCopyJob', 'Stop-VBRBackupCopyJob'),
    @('Agent backup', 'Get-VBRComputerBackupJob', 'Disable-VBRComputerBackupJob', 'Enable-VBRComputerBackupJob', 'Stop-VBRComputerBackupJob'),
    @('Agent backup copy', 'Get-VBRComputerBackupCopyJob', 'Disable-VBRComputerBackupCopyJob', 'Enable-VBRComputerBackupCopyJob', ''),
    @('SureBackup', 'Get-VBRSureBackupJob', 'Disable-VBRSureBackupJob', 'Enable-VBRSureBackupJob', 'Stop-VBRSureBackupJob'),
    @('Plug-in', 'Get-VBRPluginJob', 'Disable-VBRPluginJob', 'Enable-VBRPluginJob', ''),
    @('CDP policy', 'Get-VBRCDPPolicy', 'Disable-VBRCDPPolicy', 'Enable-VBRCDPPolicy', ''),
    @('Tape', 'Get-VBRTapeJob', 'Disable-VBRJob', 'Enable-VBRJob', 'Stop-VBRJob'),
    @('Backup or replication', 'Get-VBRJob', 'Disable-VBRJob', 'Enable-VBRJob', 'Stop-VBRJob')
)
# A flag of a job (enabled, running), under the names its kind gives it: $null when it has none of them.
function Get-MoseFlag($Job, [string[]]$Names) {
    foreach ($name in $Names) {
        $property = $Job.PSObject.Properties[$name]
        if ($property -and $property.Value -is [bool]) { return $property.Value }
    }
    return $null
}
'@

# Every Veeam job: Kind, Id, Name, Enabled and Running ($null when its kind does not say). Throws when the Veeam
# module does not work here: this script could not enable them again either.
function Get-VeeamJobList([string]$LogFolder) {
    $lines = @(Invoke-VeeamModule -LogFolder $LogFolder -Name 'JobList' -Body ($script:VeeamJobKinds + @'

$seen = @{}
foreach ($kind in $kinds) {
    if (-not (Get-Command $kind[1] -ErrorAction SilentlyContinue)) { continue }
    $jobs = @(try { & $kind[1] -WarningAction SilentlyContinue } catch { })
    foreach ($job in $jobs) {
        $id = "$($job.Id)"
        if (-not $id -or $seen.ContainsKey($id)) { continue }
        $seen[$id] = $true
        $enabled = Get-MoseFlag $job 'IsScheduleEnabled', 'JobEnabled', 'IsEnabled', 'Enabled'
        $running = Get-MoseFlag $job 'IsRunning'
        "MOSE-JOB:$($kind[0])|$id|$enabled|$running|$($job.Name)"
    }
}
'MOSE-END'
'@))
    if ($lines -notcontains 'MOSE-END') {
        throw "the Veeam module did not answer: $(@($lines | Where-Object { $_ -notmatch '^MOSE-' -and $_.Trim() }) | Select-Object -First 1)"
    }
    foreach ($line in @($lines | Where-Object { $_ -match '^MOSE-JOB:' })) {
        $parts = ($line -replace '^MOSE-JOB:', '') -split '\|', 5
        [pscustomobject]@{
            Kind    = $parts[0]
            Id      = $parts[1]
            Enabled = $(if ($parts[2]) { $parts[2] -eq 'True' } else { $null })
            Running = $(if ($parts[3]) { $parts[3] -eq 'True' } else { $null })
            Name    = $parts[4]
        }
    }
}

# Disables, enables or stops jobs (Kind, Id), each with the cmdlet of its kind, given the job by the parameter that
# takes it. Returns Done (ids) and Failed (id: error). Throws when Veeam does not answer.
function Invoke-VeeamJobAction([string]$LogFolder, [string]$Action, [object[]]$Jobs) {
    $index = @{ Disable = 2; Enable = 3; Stop = 4 }[$Action]
    $wanted = (@($Jobs) | ForEach-Object { "'" + ("$($_.Kind)|$($_.Id)" -replace "'", "''") + "'" }) -join ', '
    $body = $script:VeeamJobKinds + @"

`$wanted = @($wanted)
foreach (`$kind in `$kinds) {
    `$ids = @(`$wanted | Where-Object { `$_.StartsWith(`$kind[0] + '|') } | ForEach-Object { `$_.Substring(`$kind[0].Length + 1) })
    if (-not `$ids.Count) { continue }
    `$command = `$kind[$index]
    if (-not `$command -or -not (Get-Command `$kind[1] -ErrorAction SilentlyContinue) -or -not (Get-Command `$command -ErrorAction SilentlyContinue)) {
        foreach (`$id in `$ids) { "MOSE-FAIL:`$id|no cmdlet to $($Action.ToLowerInvariant()) a `$(`$kind[0]) job here" }
        continue
    }
    `$parameters = @((Get-Command `$command).Parameters.Values)
    foreach (`$job in @(& `$kind[1] -WarningAction SilentlyContinue | Where-Object { `$ids -contains "`$(`$_.Id)" })) {
        try {
            `$parameter = `$parameters | Where-Object { `$type = `$_.ParameterType; if (`$type.IsArray) { `$type = `$type.GetElementType() }; `$type -ne [object] -and `$type.IsInstanceOfType(`$job) } | Select-Object -First 1
            if (-not `$parameter) { throw "`$command takes no `$(`$job.GetType().Name)" }
            `$splat = @{ `$parameter.Name = `$job }
            & `$command @splat -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null
            "MOSE-DONE:`$(`$job.Id)"
        }
        catch { "MOSE-FAIL:`$(`$job.Id)|`$(`$_.Exception.Message)" }
    }
}
'MOSE-END'
"@
    $lines = @(Invoke-VeeamModule -LogFolder $LogFolder -Name "Jobs$Action" -Body $body)
    if ($lines -notcontains 'MOSE-END') {
        throw "Veeam did not answer: $(@($lines | Where-Object { $_ -notmatch '^MOSE-' -and $_.Trim() }) | Select-Object -First 1)"
    }
    $failed = @{}
    foreach ($line in @($lines | Where-Object { $_ -match '^MOSE-FAIL:' })) {
        $parts = ($line -replace '^MOSE-FAIL:', '') -split '\|', 2
        $failed[$parts[0]] = $parts[1]
    }
    return [pscustomobject]@{ Done = @($lines | Where-Object { $_ -match '^MOSE-DONE:' } | ForEach-Object { $_ -replace '^MOSE-DONE:', '' }); Failed = $failed }
}

# The file of the jobs this script disabled, written before it disables them: a run that stops halfway leaves them
# disabled, and the next one enables them again.
function Get-DisabledJobsFile([string]$LogFolder) { return Join-Path $LogFolder 'disabled-jobs.json' }

function Read-DisabledJobs([string]$LogFolder) {
    $path = Get-DisabledJobsFile $LogFolder
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @() }
    # Inner parentheses: Windows PowerShell returns a JSON array as one object.
    return @((Get-Content -LiteralPath $path -Raw | ConvertFrom-Json))
}

function Save-DisabledJobs([string]$LogFolder, [object[]]$Jobs) {
    $path = Get-DisabledJobsFile $LogFolder
    if (-not @($Jobs).Count) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue; return }
    ConvertTo-Json -InputObject @($Jobs | Select-Object -Property Kind, Id, Name, Since) | Set-Content -LiteralPath $path -Encoding UTF8
}

# The jobs this script disabled (this run, or an earlier one that stopped halfway), enabled again. After an upgrade,
# Veeam may still be starting: tried again every 30 seconds for 5 minutes. Returns $true when all are enabled.
function Restore-VeeamJobs([string]$LogFolder) {
    $left = @(Read-DisabledJobs $LogFolder)
    if (-not $left.Count) { $script:JobsDisabled = $false; return $true }
    Write-Stage "Enabling again the $($left.Count) Veeam job(s) disabled for the installation"
    for ($attempt = 1; $attempt -le 10; $attempt++) {
        try {
            $result = Invoke-VeeamJobAction -LogFolder $LogFolder -Action Enable -Jobs $left
            foreach ($job in $left) {
                if ($result.Done -contains $job.Id) { Write-Ok "Enabled again: $($job.Name) ($($job.Kind))" }
                elseif ($result.Failed.ContainsKey($job.Id)) { Write-Warn "Not enabled again: $($job.Name) ($($job.Kind)): $($result.Failed[$job.Id])" }
                else { Write-Warn "Not found any more, left out: $($job.Name) ($($job.Kind))" }
            }
            $left = @($left | Where-Object { $result.Failed.ContainsKey($_.Id) })
            break
        }
        catch {
            if ($attempt -eq 10) { Write-Warn "Veeam does not answer: $($_.Exception.Message)"; break }
            Write-Info "Veeam does not answer yet ($($_.Exception.Message.TrimEnd('.'))): trying again in 30 seconds."
            Start-Sleep -Seconds 30
        }
    }
    Save-DisabledJobs $LogFolder $left
    if ($left.Count) {
        Write-Warn "Still disabled: $(@($left | ForEach-Object { $_.Name }) -join ', '). Enable them in the Veeam console, or run this script again: it enables them first."
        return $false
    }
    $script:JobsDisabled = $false
    return $true
}

# -DisableJobs, right before the installation: the enabled jobs written to the file, then disabled; the running ones
# end, or are stopped after -JobWaitMinutes (asked first, unless -Silent). Returns $true when none runs any more.
function Disable-VeeamJobsForInstall([string]$LogFolder) {
    try { $jobs = @(Get-VeeamJobList -LogFolder $LogFolder) }
    catch { Write-Warn "The Veeam jobs can't be disabled by this script: $($_.Exception.Message) $script:JobsAdvice"; return $false }
    $enabled = @($jobs | Where-Object { $_.Enabled -eq $true })
    $unknown = @($jobs | Where-Object { $null -eq $_.Enabled })
    if ($unknown.Count) { Write-Info "Left as they are (whether they are enabled is unknown): $(@($unknown | ForEach-Object { "$($_.Name) ($($_.Kind))" }) -join ', ')." }
    if ($enabled.Count) {
        $since = Get-Date -Format 'yyyy-MM-dd HH:mm'
        $list = @(Read-DisabledJobs $LogFolder)
        $list += @($enabled | Where-Object { @($list | ForEach-Object { $_.Id }) -notcontains $_.Id } | ForEach-Object { [pscustomobject]@{ Kind = $_.Kind; Id = $_.Id; Name = $_.Name; Since = $since } })
        Save-DisabledJobs $LogFolder $list
        $script:JobsDisabled = $true
        Write-Stage "Disabling the $($enabled.Count) enabled Veeam job(s) for the installation (enabled again after it)"
        try {
            $result = Invoke-VeeamJobAction -LogFolder $LogFolder -Action Disable -Jobs $enabled
            foreach ($job in $enabled) {
                if ($result.Done -contains $job.Id) { Write-Info "Disabled: $($job.Name) ($($job.Kind))" }
                else { Write-Warn "Not disabled: $($job.Name) ($($job.Kind))$(if ($result.Failed.ContainsKey($job.Id)) { ": $($result.Failed[$job.Id])" })" }
            }
        }
        catch { Write-Warn "The jobs could not be disabled: $($_.Exception.Message)"; return $false }
    }
    else {
        Write-Info 'No Veeam job is enabled.'
    }

    # The running ones end, or are stopped.
    $deadline = (Get-Date).AddMinutes([math]::Max(0, $JobWaitMinutes))
    while ($true) {
        $running = @(Get-VeeamRunningJobs -LogFolder $LogFolder)
        if (-not $running.Count) { Write-Ok 'No Veeam job is running.'; return $true }
        if ((Get-Date) -ge $deadline) { break }
        Write-Info "Still running: $($running -join ', '). Looking again in a minute (until $($deadline.ToString('HH:mm')), -JobWaitMinutes)."
        Start-Sleep -Seconds 60
    }
    $stop = if ($Silent) { $true } else { Read-YesNo "Still running: $($running -join ', '). Stop them (once enabled again, they run at their next schedule)?" }
    if (-not $stop) { return $false }
    $names = @($running | ForEach-Object { $_ -replace '\s\([^()]*\)$', '' })
    $toStop = @($jobs | Where-Object { $names -contains $_.Name })
    if ($toStop.Count) {
        Write-Stage "Stopping $($toStop.Count) Veeam job(s)"
        try {
            $result = Invoke-VeeamJobAction -LogFolder $LogFolder -Action Stop -Jobs $toStop
            foreach ($job in $toStop) {
                if ($result.Done -contains $job.Id) { Write-Info "Stopped: $($job.Name)" } else { Write-Warn "Not stopped: $($job.Name)$(if ($result.Failed.ContainsKey($job.Id)) { ": $($result.Failed[$job.Id])" })" }
            }
        }
        catch { Write-Warn "The jobs could not be stopped: $($_.Exception.Message)" }
    }
    for ($i = 0; $i -lt 10; $i++) {
        $running = @(Get-VeeamRunningJobs -LogFolder $LogFolder)
        if (-not $running.Count) { Write-Ok 'No Veeam job is running.'; return $true }
        Start-Sleep -Seconds 30
    }
    Write-Warn "Still running: $($running -join ', '). Stop them in the Veeam console, then run this again."
    return $false
}

# Step 2, the jobs. Handled (-DisableJobs, or accepted when asked): whether this script can disable them and enable
# them again, said; they are disabled right before the installation, so that the backups go on during the download.
# Not handled: none may run (Confirm-NoVeeamJob), and when some do, disabling them is offered (not with -Silent).
function Confirm-VeeamJobs([string]$LogFolder, [string]$Kind) {
    if (-not $script:HandleJobs) {
        $running = @(Get-VeeamRunningJobs -LogFolder $LogFolder)
        if (-not $running.Count) { Write-Ok 'No Veeam job is running.'; return $true }
        if ($AnalyzeOnly -or $Force -or $Silent) {
            if (-not $Force) { Write-Info 'With -DisableJobs, this script disables the jobs right before the installation and enables the same ones again after it.' }
            return Confirm-NoVeeamJob -LogFolder $LogFolder -Kind $Kind
        }
        Write-Warn "Veeam jobs are running: $($running -join ', '). $(if ($Kind -eq 'Iso') { "Veeam's setup refuses to install while a job runs." } else { 'The patch needs the Veeam services stopped.' })"
        if (-not (Read-YesNo 'Disable the enabled Veeam jobs right before the installation (the running ones end, or are stopped), and enable the same ones again after it?')) {
            return Confirm-NoVeeamJob -LogFolder $LogFolder -Kind $Kind
        }
        $script:HandleJobs = $true
    }
    try {
        $jobs = @(Get-VeeamJobList -LogFolder $LogFolder)
    }
    catch {
        Write-Warn "The jobs can't be disabled by this script: $($_.Exception.Message)"
        $script:HandleJobs = $false
        return Confirm-NoVeeamJob -LogFolder $LogFolder -Kind $Kind
    }
    $enabled = @($jobs | Where-Object { $_.Enabled -eq $true })
    $running = @($jobs | Where-Object { $_.Running -eq $true })
    Write-Ok "$($jobs.Count) Veeam job(s), $($enabled.Count) enabled$(if ($running.Count) { ", $($running.Count) running" }): disabled right before the installation, then enabled again (-DisableJobs)."
    return $true
}

# The size of a file on a web server.
function Get-RemoteSize([string]$Url) {
    $request = [Net.HttpWebRequest]::Create($Url)
    $request.Method = 'HEAD'
    $request.UserAgent = 'MOSE'
    $request.Timeout = 30000
    $response = $request.GetResponse()
    try { return [long]$response.ContentLength } finally { $response.Close() }
}

# Downloads a file into $Path.part, then renames it: an interrupted download resumes where it stopped, in this run
# (5 attempts) or the next. A bar, and a line at each 10% for the Script Manager and the logs.
function Save-VeeamDownload([string]$Url, [string]$Path, [long]$Size) {
    # Start.ps1 hides the progress bars for its own downloads; this one shows its own.
    $ProgressPreference = 'Continue'
    $name = Split-Path -Leaf $Path
    $part = "$Path.part"
    $activity = "Downloading $name"
    $start = Get-Date
    for ($attempt = 1; ; $attempt++) {
        $done = if (Test-Path -LiteralPath $part) { [long](Get-Item -LiteralPath $part).Length } else { [long]0 }
        if ($Size -gt 0 -and $done -gt $Size) {
            Remove-Item -LiteralPath $part -Force
            $done = 0
        }
        if ($Size -gt 0 -and $done -eq $Size) {
            break
        }
        $response = $null
        $stream = $null
        $file = $null
        try {
            $request = [Net.HttpWebRequest]::Create($Url)
            $request.UserAgent = 'MOSE'
            $request.Timeout = 60000
            $request.ReadWriteTimeout = 300000
            if ($done -gt 0) {
                $request.AddRange([long]$done)
                Write-Info "Resuming $name at $(Format-Size $done)."
            }
            $response = $request.GetResponse()
            # A server that ignores the range sends the whole file: started again.
            if ($done -gt 0 -and [int]$response.StatusCode -ne 206) {
                $done = 0
            }
            $total = if ($Size -gt 0) { $Size } else { $done + [long]$response.ContentLength }
            $stream = $response.GetResponseStream()
            $file = New-Object IO.FileStream($part, $(if ($done -gt 0) { [IO.FileMode]::Append } else { [IO.FileMode]::Create }), [IO.FileAccess]::Write)
            $buffer = New-Object byte[] 1048576
            $shown = [datetime]::MinValue
            $nextLine = [math]::Floor(100 * $done / [math]::Max($total, 1) / 10) * 10 + 10
            $sessionStart = Get-Date
            $sessionDone = [long]0
            while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $file.Write($buffer, 0, $read)
                $done += $read
                $sessionDone += $read
                $now = Get-Date
                if (($now - $shown).TotalMilliseconds -ge 500) {
                    $shown = $now
                    $speed = $sessionDone / [math]::Max(($now - $sessionStart).TotalSeconds, 0.1)
                    $percent = [int][math]::Min(100, [math]::Floor(100 * $done / [math]::Max($total, 1)))
                    $left = if ($speed -gt 0) { ' {0:hh\:mm\:ss} left' -f [timespan]::FromSeconds([math]::Min(($total - $done) / $speed, 863999)) } else { '' }
                    Write-Progress -Activity $activity -Status ("$percent% - $(Format-Size $done) of $(Format-Size $total), {0:N1} MB/s,$left" -f ($speed / 1MB)) -PercentComplete $percent
                }
                if ($total -gt 0 -and $nextLine -le 100 -and $done * 100 -ge $nextLine * $total) {
                    Write-Info "$($name): $nextLine% ($(Format-Size $done) of $(Format-Size $total), $(Format-Elapsed $start))"
                    $nextLine += 10
                }
            }
            if ($total -gt 0 -and $done -lt $total) {
                throw "the connection closed at $(Format-Size $done) of $(Format-Size $total)"
            }
            break
        }
        catch {
            # The network's error, not PowerShell's "Exception calling Read" around it.
            $reason = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
            if ($attempt -ge 5) {
                throw "The download of $name stopped: $reason Run this again to resume it."
            }
            Write-Warn "The download stopped ($reason): trying again in 30 seconds."
            Start-Sleep -Seconds 30
        }
        finally {
            if ($file) { $file.Dispose() }
            if ($stream) { $stream.Dispose() }
            if ($response) { $response.Close() }
            Write-Progress -Activity $activity -Completed
        }
    }
    Move-Item -LiteralPath $part -Destination $Path -Force
    Write-Info "$($name): downloaded in $(Format-Elapsed $start)."
}

# Checks a file against the hash of Veeam's KB: $true, or $false with a warning.
function Test-VeeamFileHash([string]$Path, [object]$Release) {
    $size = (Get-Item -LiteralPath $Path).Length
    Write-Info "Checking its $($Release.HashAlgorithm) against Veeam's KB$(if ($size -gt 2GB) { ' (a few minutes for ' + (Format-Size $size) + ')' })..."
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm $Release.HashAlgorithm).Hash
    if ($actual -eq $Release.Hash) {
        Write-Ok "$($Release.HashAlgorithm) matches Veeam's KB: $actual"
        return $true
    }
    Write-Warn "$($Release.HashAlgorithm) does NOT match Veeam's KB: $actual instead of $($Release.Hash)."
    return $false
}

# What the error codes of Veeam's silent setup mean.
$script:SetupErrors = @{
    0 = 'Installation has been completed successfully.'; 1 = 'Product is already installed.'
    11 = 'Unable to start the setup program, because machine reboot is pending: restart the server, then run this again.'
    12 = 'Reboot is required to finalize prerequisites installation.'; 13 = 'Reboot is required to finalize the product installation.'
    14 = 'Logoff is required to finalize the product installation.'; 101 = 'Failed to start the installer.'
    102 = 'Invalid answer file provided.'; 103 = 'Invalid launch conditions: something on this server stops the setup (running jobs, the account, an unsupported system or upgrade path...).'
    104 = 'Failed to initialize setup properties.'
    105 = 'Failed to validate setup properties (the Veeam Backup Service account password, or the SQL Server password with SQL authentication: run the setup wizard).'
    106 = 'System configuration check detected some issues (see the setup log).'; 107 = 'Failed to install prerequisites.'
    108 = 'Failed to install a database server.'; 109 = 'Failed to install the product.'; 110 = 'Failed to update the product.'
    111 = 'Failed to change a service status.'; 112 = 'Failed to uninstall the product.'; 113 = 'Unexpected error occurred.'
}

# The answer file of an ISO upgrade, from the ISO's template (\Setup\Silent\AnswerFiles\VBR\VbrAnswerFile_upgrade.xml):
# its required properties set, and the optional ones not given removed, as Veeam asks (one left empty fails the
# upgrade). Written by itself when the template is not there.
function New-UpgradeAnswerFile([string]$Template, [string]$Path, [System.Collections.IDictionary]$Properties) {
    $xml = $null
    if ($Template -and (Test-Path -LiteralPath $Template -PathType Leaf)) {
        try { $xml = [xml](Get-Content -LiteralPath $Template -Raw) } catch { $xml = $null }
    }
    if (-not $xml -or $xml.DocumentElement.LocalName -ne 'unattendedInstallationConfiguration' -or @($xml.SelectNodes("//*[local-name()='property'][@name]")).Count -eq 0) {
        $xml = [xml]'<?xml version="1.0" encoding="utf-8"?><unattendedInstallationConfiguration bundle="Vbr" mode="upgrade" version="1.0"><properties></properties></unattendedInstallationConfiguration>'
    }
    $xml.DocumentElement.SetAttribute('bundle', 'Vbr')
    $xml.DocumentElement.SetAttribute('mode', 'upgrade')
    $existing = @($xml.SelectNodes("//*[local-name()='property'][@name]"))
    $parent = if ($existing.Count -gt 0) { $existing[0].ParentNode } else { $xml.SelectSingleNode("//*[local-name()='properties']") }
    if (-not $parent) {
        $parent = $xml.DocumentElement.AppendChild($xml.CreateElement('properties', $xml.DocumentElement.NamespaceURI))
    }
    foreach ($node in $existing) {
        if (-not $Properties.Contains($node.GetAttribute('name'))) {
            [void]$node.ParentNode.RemoveChild($node)
        }
    }
    foreach ($name in $Properties.Keys) {
        $node = @($parent.ChildNodes | Where-Object { $_.LocalName -eq 'property' -and $_.GetAttribute('name') -eq $name }) | Select-Object -First 1
        if (-not $node) {
            $node = $xml.CreateElement('property', $parent.NamespaceURI)
            $node.SetAttribute('name', $name)
            [void]$parent.AppendChild($node)
        }
        $node.SetAttribute('value', "$($Properties[$name])")
    }
    $xml.Save($Path)
}

# The text of a file another program wrote or is still writing: UTF-16 (with or without its mark), UTF-8 or the
# system's own code page. Only its end with $Last (a number of bytes). Empty when it cannot be read.
function Read-ProgramText([string]$Path, [long]$Last = 0) {
    $bytes = New-Object byte[] 0
    $mark = New-Object byte[] 2
    try {
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
        try {
            [void]$stream.Read($mark, 0, 2)
            $from = if ($Last -gt 0 -and $stream.Length -gt $Last) { $stream.Length - $Last } else { 0 }
            $stream.Position = $from - $from % 2
            $memory = New-Object IO.MemoryStream
            $stream.CopyTo($memory)
            $bytes = $memory.ToArray()
        }
        finally { $stream.Dispose() }
    }
    catch { return '' }
    if ($bytes.Length -eq 0) { return '' }
    # UTF-16 without its mark: every second byte of plain text is zero.
    $utf16 = $bytes.Length -ge 2 -and (($mark[0] -eq 0xFF -and $mark[1] -eq 0xFE) -or ($mark[0] -ne 0 -and $mark[1] -eq 0))
    if ($utf16) { $text = [Text.Encoding]::Unicode.GetString($bytes, 0, $bytes.Length - $bytes.Length % 2) }
    else {
        try { $text = (New-Object Text.UTF8Encoding($false, $true)).GetString($bytes) } catch { $text = [Text.Encoding]::Default.GetString($bytes) }
    }
    return $text.TrimStart([char]0xFEFF).Replace("$([char]0)", '')
}

# Runs an installer and waits for it: what it writes, as it comes, and a line every minute. Returns its exit code.
function Invoke-Installer([string]$FilePath, [string]$Arguments, [string]$Activity, [string]$LogFolder) {
    $ProgressPreference = 'Continue'
    $output = Join-Path $LogFolder "installer_$(Get-Date -Format 'yyyyMMdd_HHmmss').out"
    $errorOutput = "$output.err"
    $process = Start-Process -FilePath $FilePath -ArgumentList $Arguments -PassThru -NoNewWindow -RedirectStandardOutput $output -RedirectStandardError $errorOutput
    # Read now: without it, Windows PowerShell gives no exit code at the end.
    $null = $process.Handle
    $start = Get-Date
    $shownLines = 0
    $minutes = 0
    while (-not $process.WaitForExit(5000)) {
        # The last line may still be being written: it is shown once complete.
        $lines = @((Read-ProgramText $output) -split '\r?\n')
        for ($i = $shownLines; $i -lt $lines.Count - 1; $i++) { if ("$($lines[$i])".Trim()) { Write-Host "    $($lines[$i])" } }
        $shownLines = [Math]::Max($shownLines, $lines.Count - 1)
        Write-Progress -Activity $Activity -Status "$(Format-Elapsed $start) elapsed"
        $elapsed = [int][Math]::Floor(((Get-Date) - $start).TotalMinutes)
        if ($elapsed -gt $minutes) {
            $minutes = $elapsed
            Write-Info "$Activity`: still running ($(Format-Elapsed $start))."
        }
    }
    $process.WaitForExit()
    foreach ($file in $output, $errorOutput) {
        $lines = @((Read-ProgramText $file) -split '\r?\n')
        $from = if ($file -eq $output) { $shownLines } else { 0 }
        for ($i = $from; $i -lt $lines.Count; $i++) { if ("$($lines[$i])".Trim()) { Write-Host "    $($lines[$i])" } }
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    }
    Write-Progress -Activity $Activity -Completed
    Write-Info "$Activity ended in $(Format-Elapsed $start), exit code $($process.ExitCode)."
    return [int]$process.ExitCode
}

# The result file of Veeam's silent setup (UnattendedInstallationResult_*.xml), written after $Since: its error code
# and message. Veeam writes one <event id="103" title="..."><description>...</description></event> for each problem;
# without events, the code and message are looked for whatever their element or attribute names.
function Read-SetupResult([string[]]$Folders, [datetime]$Since) {
    $file = @($Folders | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter 'UnattendedInstallationResult_*.xml' -File -ErrorAction SilentlyContinue } |
        Where-Object { $_.LastWriteTime -ge $Since.AddMinutes(-1) } | Sort-Object -Property LastWriteTime -Descending | Select-Object -First 1)
    if (-not $file) { return $null }
    $result = [pscustomobject]@{ Path = $file[0].FullName; Code = $null; Message = '' }
    try {
        $xml = [xml](Read-ProgramText $file[0].FullName)
        $events = @($xml.SelectNodes("//*[local-name()='event'][@id]") | ForEach-Object {
                $title = $_.GetAttribute('title').Trim()
                $description = "$(@($_.ChildNodes | Where-Object { $_.LocalName -eq 'description' } | ForEach-Object { $_.InnerText.Trim() }) -join ' ')".Trim()
                [pscustomobject]@{ Id = $_.GetAttribute('id').Trim(); Text = (@($title, $description) | Where-Object { $_ } | Select-Object -Unique) -join ' ' }
            })
        if ($events.Count -gt 0) {
            # The error first: 0, 1 and 12 to 14 are not failures.
            $main = @(@($events | Where-Object { $_.Id -match '^\d+$' -and [int]$_.Id -notin 0, 1, 12, 13, 14 }) + $events | Select-Object -First 1)[0]
            if ($main.Id -match '^-?\d+$') { $result.Code = [int]$main.Id }
            $result.Message = @($events | Where-Object { $_.Text } | ForEach-Object { $_.Text }) -join "`n"
            return $result
        }
        $items = @($xml.SelectNodes('//*') | ForEach-Object { $_; $_.Attributes })
        foreach ($item in $items) {
            if (-not $item) { continue }
            $name = "$($item.LocalName)"
            $value = if ($item -is [System.Xml.XmlAttribute]) { $item.Value } elseif (-not $item.HasChildNodes -or ($item.ChildNodes.Count -eq 1 -and $item.FirstChild -is [System.Xml.XmlText])) { $item.InnerText } else { '' }
            if ($null -eq $result.Code -and $name -match '(?i)^(error.?code|code|result.?code|exit.?code)$' -and "$value".Trim() -match '^-?\d+$') { $result.Code = [int]"$value".Trim() }
            elseif (-not $result.Message -and $name -match '(?i)(message|description|error)$' -and "$value".Trim()) { $result.Message = "$value".Trim() }
        }
    }
    catch {
        $result.Message = (Read-ProgramText $file[0].FullName).Trim()
    }
    return $result
}

# Why the last installation failed, from what is on this server: Veeam's result file, the errors in the setup's logs,
# the services, PowerShell 7, Windows' events. It changes nothing. It shows what it finds, writes it to a text file, and
# puts that file with the setup's logs in a zip file. Returns the path of the zip file, or nothing when there is none.
function Invoke-Diagnosis([string]$LogFolder, [string]$Stamp) {
    # One thing that cannot be read must not hide the others.
    $ErrorActionPreference = 'Continue'
    $report = New-Object System.Collections.Generic.List[string]
    $findings = New-Object System.Collections.Generic.List[string]
    # Shows a line and keeps it for the text file; a password in a log line is hidden.
    function Add-Report([string]$Kind, [string]$Text) {
        $Text = $Text -replace '(?i)((?:password|passwd|pwd)\w*"?\s*(?:value\s*)?[=:]\s*)("[^"]*"|\S+)', '$1***'
        switch ($Kind) {
            'Stage' { Write-Stage $Text; $report.Add(''); $report.Add("==> $Text") }
            'Warn' { Write-Warn $Text; $report.Add("[!] $Text") }
            'Ok' { Write-Ok $Text; $report.Add("[ok] $Text") }
            'Line' { if ($Text.Length -gt 400) { $Text = "$($Text.Substring(0, 400))..." }; Write-Host "    $Text"; $report.Add("    $Text") }
            default { Write-Info $Text; $report.Add("[*] $Text") }
        }
    }

    Add-Report Stage 'Diagnosis: this server'
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $build = try { Get-VeeamInstalledBuild } catch { $null }
    Add-Report Info "Veeam Backup & Replication: $(if ($build) { $build } else { 'its build could not be read' })."
    foreach ($product in @(Get-VeeamProducts)) { Add-Report Line "$($product.Name) $($product.Version)" }
    Add-Report Info "Windows: $([Environment]::OSVersion.Version), run by $($identity.Name), Windows PowerShell $($PSVersionTable.PSVersion)."
    if ($identity.IsSystem) { $findings.Add("This runs as SYSTEM, and Veeam's silent setup refuses it: use an administrator's account.") }
    $systemFree = Get-FreeSpace $env:SystemDrive
    Add-Report Info "Free on $($env:SystemDrive) $(Format-Size $systemFree)."
    if ($systemFree -lt 10GB) { $findings.Add("$env:SystemDrive has only $(Format-Size $systemFree) free.") }

    # ---- What the setup wrote ----
    $folders = @(@($LogFolder, (Join-Path $env:ProgramData 'Veeam\Setup\Temp')) | Where-Object { Test-Path -LiteralPath $_ })
    $files = @($folders | ForEach-Object { Get-ChildItem -LiteralPath $_ -File -Recurse -ErrorAction SilentlyContinue } |
        Where-Object { $_.Extension -in '.log', '.txt', '.xml' -and $_.Name -notmatch '^(answer_|Diagnose_)' } | Sort-Object -Property LastWriteTime -Descending)
    $setupFiles = @($files | Where-Object { $_.Name -notmatch '^Update-Veeam_' })

    Add-Report Stage "Diagnosis: the setup's result"
    $result = Read-SetupResult -Folders $folders -Since ([datetime]'2000-01-01')
    $reference = $null
    if ($result) {
        $reference = (Get-Item -LiteralPath $result.Path -ErrorAction SilentlyContinue).LastWriteTime
        $meaning = if ($null -ne $result.Code -and $script:SetupErrors.ContainsKey($result.Code)) { $script:SetupErrors[$result.Code] } else { '' }
        Add-Report Info "$($result.Path)$(if ($reference) { ", written $($reference.ToString('yyyy-MM-dd HH:mm'))" })"
        Add-Report Info "Code: $(if ($null -ne $result.Code) { $result.Code } else { 'none' }). $meaning"
        foreach ($line in ("$($result.Message)" -split '\r?\n')) { if ($line.Trim()) { Add-Report Line $line.Trim() } }
        if ($null -eq $result.Code -or $result.Code -notin 0, 1, 2) {
            $findings.Add("Veeam's setup says$(if ($null -ne $result.Code) { " (code $($result.Code))" }): $(if ($result.Message) { ("$($result.Message)" -split '\r?\n' | Where-Object { $_.Trim() }) -join ' / ' } else { $meaning })")
        }
    }
    else {
        Add-Report Warn "No result file (UnattendedInstallationResult_*.xml) in $($folders -join ' or ')."

    }

    # ---- The errors in the logs of that run ----
    Add-Report Stage "Diagnosis: the errors in the setup's logs"
    if (-not $reference -and $setupFiles.Count -gt 0) { $reference = $setupFiles[0].LastWriteTime }
    $recent = @($setupFiles | Where-Object { $_.LastWriteTime -ge $reference.AddHours(-3) })
    $logFiles = @($recent | Where-Object { $_.Name -notlike 'UnattendedInstallationResult_*' })
    if ($logFiles.Count -eq 0) {
        Add-Report Warn "No setup log in $($folders -join ' or ')."
        if (-not $result) { $findings.Add("Veeam's setup left no result file and no log here: it never started, or it ran on another server.") }
    }
    $setupError = ''
    $errorPattern = '(?i)(\berror\b|\bfail(ed|ure|s)?\b|exception|\bfatal\b|\bunable to\b|\bcould not\b|\bcannot\b|\bdenied\b|\breturn value 3\b|\bnot (satisfied|supported|met|valid)\b)'
    $noisePattern = '(?i)(\b0 errors?\b|\berrors?( code)?\s*[:=]\s*0\b|error status: 0\b|^\s*Property\(|ErrorDialog|without errors?\b|no errors?\b)'
    $shownFiles = 0
    $stoppedByJobs = "$($result.Message)" -match '(?i)jobs are still running'
    foreach ($log in $logFiles) {
        $seen = @{}
        $found = @(foreach ($line in ((Read-ProgramText $log.FullName -Last 5MB) -split '\r?\n')) {
                if ($line -notmatch $errorPattern -or $line -match $noisePattern) { continue }
                # The same error again, at another time: once is enough.
                $key = $line -replace '[\d:.,/\-\[\]]+', ''
                if (-not $seen.ContainsKey($key)) { $seen[$key] = $true; $line.Trim() }
            })
        if ($found.Count -eq 0) { continue }
        if (@($found -match '(?i)jobs are still running').Count -gt 0) { $stoppedByJobs = $true }
        # The first error of Veeam's own log ("[date][Error] ...") is the cause; the next ones follow from it.
        if (-not $setupError) { $setupError = "$(@($found | Where-Object { $_ -match '\]\s*\[Error\]' }) | Select-Object -First 1)" -replace '^.*?\[Error\]\s*', '' }
        $shownFiles++
        if ($shownFiles -gt 8) { continue }
        Add-Report Info "$($log.FullName) ($($found.Count) different$(if ($found.Count -gt 12) { ', the last 12' })):"
        foreach ($line in @($found | Select-Object -Last 12)) { Add-Report Line $line }
    }
    if ($shownFiles -gt 8) { Add-Report Info "$($shownFiles - 8) more log(s) with errors are in the zip file." }
    if ($logFiles.Count -gt 0) {
        if ($shownFiles -eq 0) { Add-Report Info "No error line in the $($logFiles.Count) log(s) of that run." }
        Add-Report Info "The end of the newest log, $($logFiles[0].FullName):"
        foreach ($line in @((Read-ProgramText $logFiles[0].FullName -Last 1MB) -split '\r?\n' | Where-Object { $_.Trim() } | Select-Object -Last 25)) { Add-Report Line $line }
    }

    if (-not $result -and $setupError) { $findings.Insert(0, "Veeam's setup log says: $setupError") }

    # ---- What can stop the setup ----
    Add-Report Stage 'Diagnosis: services, PowerShell 7, restart, programs open'
    $services = @(Get-Service -Name 'Veeam*', 'postgresql*', 'MSSQL*' -ErrorAction SilentlyContinue)
    $stopped = @($services | Where-Object { "$($_.StartType)" -eq 'Automatic' -and "$($_.Status)" -ne 'Running' })
    foreach ($service in $services) { Add-Report Line "$($service.Status)  $($service.Name)  ($($service.StartType))" }
    if ($stopped.Count -gt 0) { $findings.Add("$($stopped.Count) automatic service(s) not running: $(($stopped | ForEach-Object { $_.Name }) -join ', '). Until the Veeam ones run, no backup runs: start them, or restart the server.") }
    elseif ($services.Count -gt 0) { Add-Report Ok 'Every automatic Veeam and database service runs.' }
    try { Add-Report Ok "PowerShell 7 works: $(Find-PowerShell7 -Required ([version]'7.0'))" }
    catch {
        # Only Veeam 13 and later need it.
        if ($build -and ([version]"$build").Major -lt 13) { Add-Report Info 'No PowerShell 7 that works here: this Veeam version does not need it.' }
        else {
            $problem = $_.Exception.Message
            Add-Report Warn $problem
            foreach ($install in @(Get-PowerShell7Install)) { foreach ($line in @(Get-PowerShell7Details $install)) { Add-Report Line $line } }
            $findings.Add($problem)
            $script:PowerShell7Broken = $true
        }
    }
    $pending = @(Get-PendingRestart)
    if ($pending.Count -gt 0) { Add-Report Warn "Windows waits for a restart: $($pending -join ', ')."; $findings.Add('Windows waits for a restart: restart the server, then install again.') }
    else { Add-Report Ok 'Windows waits for no restart.' }
    $renames = @((Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'PendingFileRenameOperations' -ErrorAction SilentlyContinue).PendingFileRenameOperations | Where-Object { "$_".Trim() })
    if ($renames.Count -gt 0) { Add-Report Info "$($renames.Count) file(s) to replace or delete at the next restart, the first: $($renames[0])" }
    $jobs = @(Get-VeeamRunningJobs -LogFolder $LogFolder)
    if ($jobs.Count -gt 0) { Add-Report Warn "Veeam jobs running now: $($jobs -join ', ')." } else { Add-Report Ok 'No Veeam job runs now.' }
    if ($jobs.Count -gt 0 -or $stoppedByJobs) { $findings.Insert([Math]::Min(1, $findings.Count), "$(if ($stoppedByJobs) { 'The setup stopped because Veeam jobs were running' } else { 'Veeam jobs are running, and the setup refuses to install then' }). $script:JobsAdvice") }
    $consoles = @(Get-Process -Name 'Veeam.Backup.Shell' -ErrorAction SilentlyContinue)
    if ($consoles.Count -gt 0) { Add-Report Warn 'The Veeam console is open on this server.'; $findings.Add('The Veeam console is open on this server: close it, in every session.') }

    # ---- Windows' events ----
    Add-Report Stage "Diagnosis: Windows' events"
    $since = if ($reference) { $reference.AddHours(-3) } else { (Get-Date).AddDays(-1) }
    $events = @(
        Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'MsiInstaller'; Level = 1, 2; StartTime = $since } -MaxEvents 50 -ErrorAction SilentlyContinue
        # An installation that ended (1033): its fourth value is its exit code.
        Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'MsiInstaller'; Id = 1033; StartTime = $since } -MaxEvents 200 -ErrorAction SilentlyContinue |
            Where-Object { $_.Properties.Count -gt 3 -and "$($_.Properties[3].Value)" -notin '0', '3010' }
        foreach ($provider in 'Application Error', '.NET Runtime') {
            Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = $provider; Level = 1, 2; StartTime = $since } -MaxEvents 50 -ErrorAction SilentlyContinue |
                Where-Object { "$($_.Message)" -match '(?i)veeam|pwsh|powershell|postgres|setup' }
        }
    )
    if ($events.Count -eq 0) { Add-Report Info "No installer error or crash since $($since.ToString('yyyy-MM-dd HH:mm'))." }
    foreach ($entry in @($events | Sort-Object -Property TimeCreated | Select-Object -Last 15)) {
        $message = (@("$($entry.Message)" -split '\r?\n' | Where-Object { $_.Trim() } | Select-Object -First 4 | ForEach-Object { $_.Trim() }) -join ' ')
        Add-Report Line "$($entry.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')) $($entry.ProviderName) $($entry.Id): $message"
    }

    Add-Report Stage 'Diagnosis: what to look at first'
    if ($findings.Count -eq 0) { Add-Report Info 'Nothing stands out: read the errors of the logs above.' }
    foreach ($finding in $findings) { Add-Report Warn $finding }

    # ---- The files ----
    $textFile = Join-Path $LogFolder "Diagnose_$Stamp.txt"
    $zip = Join-Path $LogFolder "Diagnose_$Stamp.zip"
    $folder = Join-Path $LogFolder "Diagnose_$Stamp"
    Set-Content -LiteralPath $textFile -Value $report -Encoding UTF8
    try {
        New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop | Out-Null
        Copy-Item -LiteralPath $textFile -Destination $folder -ErrorAction Stop
        $number = 0
        foreach ($file in @($recent) + @($files | Where-Object { $_.Name -match '^Update-Veeam_' } | Select-Object -First 3)) {
            if ($file.Length -gt 100MB) { continue }
            $number++
            # Read shared: a log may still be open (this run's own transcript is).
            try {
                $source = [IO.File]::Open($file.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
                try {
                    $copy = [IO.File]::Create((Join-Path $folder ('{0:00}_{1}' -f $number, $file.Name)))
                    try { $source.CopyTo($copy) } finally { $copy.Dispose() }
                }
                finally { $source.Dispose() }
            }
            catch { Write-Info "$($file.FullName) could not be read: $($_.Exception.Message)" }
        }
        Compress-Archive -Path (Join-Path $folder '*') -DestinationPath $zip -Force -ErrorAction Stop
        Write-Info "Written to $textFile"
        Write-Info "With the setup's logs, for Veeam support: $zip (it names servers and accounts: send it only to people who may see them)."
    }
    catch {
        Write-Warn "The zip file could not be written ($($_.Exception.Message)). The diagnosis is in $textFile"
        $zip = $null
    }
    finally {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $zip
}

# The update itself (see the description at the top). Returns the exit code: 0 when Veeam is up to date or was
# updated, or nothing was to be done; 1 when it failed or a check stopped it.
function Invoke-VeeamUpdate([string]$LogFolder, [string]$Stamp) {
    # Jobs an earlier run disabled for its installation and did not enable again (it stopped halfway): now.
    $pendingJobs = @(Read-DisabledJobs $LogFolder)
    if ($pendingJobs.Count) {
        Write-Warn "$($pendingJobs.Count) Veeam job(s) disabled by an earlier run of this script are still disabled: $(@($pendingJobs | ForEach-Object { $_.Name }) -join ', ')."
        if ($AnalyzeOnly) { Write-Info 'Run this without -AnalyzeOnly to enable them again (it does so first), or enable them in the Veeam console.' }
        else { [void](Restore-VeeamJobs -LogFolder $LogFolder) }
    }

    # ---- 1. What is installed, and what to install ----
    Write-Stage 'Step 1: the Veeam build installed here, and the newest one'
    if (-not (Get-Service -Name 'VeeamBackupSvc' -ErrorAction SilentlyContinue)) {
        if (@(Get-VeeamProducts | Where-Object { $_.Name -match 'Console' }).Count -gt 0) { throw 'Only the Veeam console is installed here: run this on the Veeam backup server.' }
        throw 'Veeam Backup & Replication is not installed here (no Veeam Backup Service): run this on the Veeam backup server.'
    }
    $installedText = Get-VeeamInstalledBuild
    if (-not $installedText) { throw 'The version of Veeam Backup & Replication installed here could not be read.' }
    $installed = [version]$installedText
    Write-Info "Installed: Veeam Backup & Replication $installed."
    # Its module needs PowerShell 7 from Veeam 13 on: for the configuration backup and the jobs.
    if ($installed.Major -ge 13) { [void](Confirm-PowerShell7 -LogFolder $LogFolder) }
    if ($LicenseFile -and -not (Test-Path -LiteralPath $LicenseFile -PathType Leaf)) { throw "-LicenseFile: $LicenseFile is not a file." }

    # The file given, and the build its name says (VeeamBackup&Replication_13.2.0.193_20261126.iso).
    $given = $null
    $fileFromName = $null
    if ($IsoPath) {
        if (-not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) { throw "-IsoPath: $IsoPath is not a file." }
        $given = (Resolve-Path -LiteralPath $IsoPath).ProviderPath
        if ((Split-Path -Leaf $given) -match '_(\d+\.\d+\.\d+\.\d+)_\d{8}(_patch|_update)?\.(iso|exe)$') {
            $fileFromName = [pscustomobject]@{ Version = [version]$Matches[1]; Kind = $(if ($Matches[3] -eq 'exe') { 'PatchExe' } elseif ($Matches[2]) { 'PatchIso' } else { 'Iso' }) }
        }
        elseif ($given -notmatch '\.(iso|exe)$') {
            throw "-IsoPath: give a Veeam ISO or patch .exe, not $(Split-Path -Leaf $given)."
        }
        else {
            Write-Warn "The build of $(Split-Path -Leaf $given) is not in its name (as Veeam names its files): it is installed as given, without checking it."
        }
    }

    $builds = $null
    if (-not $given -or $fileFromName) {
        try {
            $builds = @(Get-VeeamBuildList)
        }
        catch {
            if (-not $given) {
                throw "Veeam's list of builds (https://www.veeam.com/kb2680) could not be read from this server: $($_.Exception.Message) Without internet here, download the file on another computer (KB2680 gives the KB of each build, which names its files) and give it with -IsoPath."
            }
            Write-Warn "Veeam's list of builds could not be read ($($_.Exception.Message)): $(Split-Path -Leaf $given) is installed without checking it."
        }
    }

    $target = $null
    if ($builds) {
        $latest = Get-VeeamLatestBuilds -Builds $builds
        $newest = @($latest.Values | Sort-Object -Property Version -Descending)[0]
        $sameMajor = $latest["$($installed.Major)"]
        switch -Regex ($TargetVersion) {
            '^latest$' { $target = $sameMajor }
            '^newest$' { $target = $newest }
            '^\d+\.\d+\.\d+\.\d+$' {
                $target = @($builds | Where-Object { -not $_.Appliance -and $_.Version -eq [version]$TargetVersion }) | Select-Object -First 1
                if (-not $target) { throw "-TargetVersion $TargetVersion is not a Veeam Backup & Replication build of KB2680." }
            }
            default { throw "-TargetVersion: latest, newest or a build such as 13.2.0.193, not $TargetVersion." }
        }
        if ($fileFromName -and $TargetVersion -eq 'latest') {
            # The file given decides.
            $target = @($builds | Where-Object { -not $_.Appliance -and $_.Version -eq $fileFromName.Version }) | Select-Object -First 1
            if (-not $target) { $target = [pscustomobject]@{ Version = $fileFromName.Version; Kb = ''; Date = $null } }
        }
        if (-not $target) { throw "KB2680 lists no build of Veeam $($installed.Major)." }
        if ($sameMajor) {
            $newer = if ($newest.Version.Major -gt $installed.Major) { "; newest release: $($newest.Version) ($($newest.Date.ToString('yyyy-MM-dd')))" } else { '' }
            Write-Info "Newest of Veeam $($installed.Major): $($sameMajor.Version) ($($sameMajor.Date.ToString('yyyy-MM-dd')))$newer."
        }
        if ($target.Version -le $installed) {
            Write-Ok "Veeam is up to date: $installed$(if ($TargetVersion -eq 'latest') { " is the latest build of Veeam $($installed.Major)" } else { " (target $($target.Version))" })."
            if ($TargetVersion -eq 'latest' -and $newest.Version.Major -gt $installed.Major) {
                Write-Info "Veeam $($newest.Version) is out: an upgrade to a new major version. Read its release notes (https://www.veeam.com/$($newest.Kb)), then run this with -TargetVersion newest."
            }
            return 0
        }
    }
    elseif ($fileFromName) {
        $target = [pscustomobject]@{ Version = $fileFromName.Version; Kb = ''; Date = $null }
    }
    if ($fileFromName -and $fileFromName.Version -le $installed) {
        Write-Ok "$installed is installed: $(Split-Path -Leaf $given) is not newer."
        return 0
    }
    $majorUpgrade = $target -and $target.Version.Major -gt $installed.Major
    if ($target) {
        Write-Info "To install: Veeam Backup & Replication $($target.Version)$(if ($target.Kb) { " (https://www.veeam.com/$($target.Kb))" })."
    }
    if ($majorUpgrade) {
        Write-Warn "From Veeam $($installed.Major) to $($target.Version.Major): an upgrade. Check its release notes first: the upgrade path from $installed, the supported systems, the license, and that Enterprise Manager and the other Veeam products are upgraded before or with it."
    }

    # ---- 2. The file ----
    $release = $null
    if ($target -and $target.Kb) {
        try {
            $files = @(Get-VeeamReleaseFiles -Kb $target.Kb)
            if ($given) {
                $release = @($files | Where-Object { $_.FileName -eq (Split-Path -Leaf $given) }) | Select-Object -First 1
            }
            else {
                $release = Select-VeeamFile -Files $files -Target $target.Version -Installed $installed
                if (-not $release) { throw "https://www.veeam.com/$($target.Kb) names no file for $($target.Version)." }
            }
        }
        catch {
            if (-not $given) { throw "The files of $($target.Version) could not be read: $($_.Exception.Message) Download it from Veeam and give it with -IsoPath." }
            Write-Warn "The files of $($target.Version) could not be read from Veeam's KB: $($_.Exception.Message)"
        }
    }
    if ($given) {
        $file = $given
        $kind = if ($release) { $release.Kind } elseif ($fileFromName) { $fileFromName.Kind } elseif ($given -match '\.exe$') { 'PatchExe' } else { 'Iso' }
        Write-Info "File given: $given$(if (-not $release) { " (not in Veeam's KB: its hash is not checked)" })."
    }
    else {
        $kind = $release.Kind
        $file = Join-Path $DownloadFolder $release.FileName
        $what = if ($kind -eq 'PatchExe') { "the patch for the $($installed.Major).$($installed.Minor).$($installed.Build) line" } else { 'the full ISO' }
        Write-Info "File: $($release.FileName), $what, from $($release.Url)"
    }
    if ($kind -in 'PatchIso', 'UpdateIso') {
        throw "$(Split-Path -Leaf $file) is a patch ISO: give its patch .exe (in its Updates folder) or the full ISO with -IsoPath."
    }

    # ---- 3. Checks ----
    Write-Stage 'Step 2: checks'
    $stop = $false
    $size = [long]0
    if (-not $given -and -not (Test-Path -LiteralPath $file -PathType Leaf)) {
        try { $size = Get-RemoteSize $release.Url } catch { Write-Warn "The size of the download could not be read: $($_.Exception.Message)" }
        if ($size -gt 0) {
            $partial = if (Test-Path -LiteralPath "$file.part") { (Get-Item -LiteralPath "$file.part").Length } else { 0 }
            $free = Get-FreeSpace $DownloadFolder
            $needed = $size - $partial + 1GB
            if ($free -lt $needed) {
                Write-Warn "The download needs $(Format-Size $needed) free in $DownloadFolder, which has $(Format-Size $free): free some, or choose another drive with -DownloadFolder."
                $stop = $true
            }
            else { Write-Ok "Free space for the download ($(Format-Size $size)): $(Format-Size $free) in $DownloadFolder." }
        }
    }
    if ($kind -eq 'Iso') {
        $systemFree = Get-FreeSpace $env:SystemDrive
        if ($systemFree -lt 10GB) { Write-Warn "$env:SystemDrive has $(Format-Size $systemFree) free: the upgrade needs several GB. Free some first." }
        if ([Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) {
            Write-Warn "Veeam's silent setup does not run as SYSTEM: run this under an administrator's account."
            $stop = $true
        }
    }
    if (-not $stop -and -not (Confirm-VeeamJobs -LogFolder $LogFolder -Kind $kind)) { $stop = $true }
    $pending = @(Get-PendingRestart)
    if ($pending.Count -gt 0) {
        Write-Warn "Windows waits for a restart ($($pending -join ', ')): Veeam's setup does not start before it. Restart the server first."
        if (-not $AnalyzeOnly -and -not $stop -and -not (Confirm-GoOn 'Go on anyway?')) { $stop = $true }
    }
    if ($kind -eq 'Iso' -and @(Get-VeeamProducts | Where-Object { $_.Name -match 'Enterprise Manager' }).Count -gt 0) {
        Write-Warn 'Veeam Backup Enterprise Manager is also on this server: it must be upgraded first, with the setup wizard of the ISO. This script upgrades Veeam Backup & Replication only.'
        if (-not $AnalyzeOnly -and -not $stop -and -not (Confirm-GoOn 'Go on without upgrading Enterprise Manager?')) { $stop = $true }
    }
    $account = "$((Get-CimInstance -ClassName Win32_Service -Filter "Name='VeeamBackupSvc'" -ErrorAction SilentlyContinue).StartName)"
    $customAccount = $account -and $account -notmatch '(?i)^(LocalSystem|NT AUTHORITY\\SYSTEM|\.\\LocalSystem)$'
    if ($customAccount -and $kind -eq 'Iso') {
        $silentNote = if ($Silent) { ', which -Silent cannot ask: if the setup fails with error 105, run this without -Silent' } else { '' }
        Write-Warn "The Veeam Backup Service runs as $($account): the upgrade may need its password$silentNote."
    }
    if (Test-VeeamUpdaterVersion "$installed") {
        Write-Info 'Veeam Updater (Veeam 13.1 and later) also installs updates on this server, at the time set in its settings (in the web UI): this script installs now.'
    }
    if ($AnalyzeOnly) {
        Write-Info 'Nothing was downloaded or installed (-AnalyzeOnly).'
        return 0
    }
    if ($stop) {
        Write-Warn 'Nothing was installed.'
        return 1
    }
    if (-not $Silent) {
        $what = "$(Split-Path -Leaf $file)$(if ($majorUpgrade) { ' (an upgrade to a new major version)' })"
        if (-not (Read-YesNo "Install $what now? It accepts Veeam's license agreements and stops the Veeam services while it runs")) {
            Write-Info 'Nothing was installed.'
            return 0
        }
    }
    $servicePassword = $null
    if ($customAccount -and $kind -eq 'Iso' -and -not $Silent) {
        $secure = Read-Host -Prompt "Password of $account, for the Veeam Backup Service (Enter if the setup does not need it)" -AsSecureString
        if ($secure.Length -gt 0) { $servicePassword = $secure }
    }

    # ---- 4. Configuration backup ----
    if ($SkipConfigurationBackup) {
        Write-Info 'No configuration backup (-SkipConfigurationBackup).'
    }
    else {
        Write-Stage 'Step 3: configuration backup (the Configuration Backup job of Veeam)'
        $backup = $null
        $backupError = ''
        try { $backup = Invoke-ConfigurationBackup -LogFolder $LogFolder } catch { $backupError = $_.Exception.Message }
        if ($backup) { foreach ($line in $backup.Lines) { Write-Host "    $line" } }
        if ($backup -and $backup.Result -match '^(Success|Warning)$') {
            Write-Ok "Configuration backup: $($backup.Result)."
        }
        else {
            $why = if ($backupError) { $backupError } elseif ($backup -and $backup.Result) { "result $($backup.Result)" } else { 'no result' }
            Write-Warn "The configuration backup failed: $($why.TrimEnd('.'))."
            Write-Info 'It can also be run in the Veeam console: main menu, Configuration Backup, Backup now.'
            $goOn = if ($Silent) { $false } else { Read-YesNo 'Go on without a configuration backup?' }
            if (-not $goOn) {
                Write-Warn "Nothing was installed.$(if ($Silent) { ' Fix the Configuration Backup job, or run this with -SkipConfigurationBackup.' })"
                return 1
            }
        }
    }

    # ---- 5. Download and check ----
    $downloaded = $false
    if ($release) {
        Write-Stage "Step 4: $(if ($given) { 'checking the file given' } else { "downloading $($release.FileName)" })"
        if (-not $given -and (Test-Path -LiteralPath $file -PathType Leaf)) {
            Write-Info "$file is already here."
            if (-not (Test-VeeamFileHash -Path $file -Release $release)) {
                Remove-Item -LiteralPath $file -Force
                Write-Info 'It is downloaded again.'
            }
        }
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
            Save-VeeamDownload -Url $release.Url -Path $file -Size $size
            $downloaded = $true
            if (-not (Test-VeeamFileHash -Path $file -Release $release)) {
                Remove-Item -LiteralPath $file -Force
                throw 'The file downloaded is not the one Veeam published: deleted. Run this again.'
            }
        }
        elseif ($given -and -not (Test-VeeamFileHash -Path $file -Release $release)) {
            throw "$file is not the file Veeam published: nothing was installed."
        }
    }

    # The jobs disabled now (the backups went on during the download), or none may run: a job may have started
    # during the configuration backup and the download.
    if ($script:HandleJobs) {
        if (-not (Disable-VeeamJobsForInstall -LogFolder $LogFolder)) {
            [void](Restore-VeeamJobs -LogFolder $LogFolder)
            Write-Warn "Nothing was installed. The next run uses the file already here: $file"
            return 1
        }
    }
    else {
        Write-Info 'Looking at the running jobs again, before the installation.'
        if (-not (Confirm-NoVeeamJob -LogFolder $LogFolder -Kind $kind)) {
            Write-Warn "Nothing was installed. The next run uses the file already here: $file"
            return 1
        }
    }

    # ---- 6. Installation ----
    Write-Stage "Step 5: installing $(Split-Path -Leaf $file) (often 15 to 60 minutes; the Veeam services stop meanwhile)"
    $installStart = Get-Date
    $needsRestart = $false
    $setupFailed = $false
    if ($kind -eq 'PatchExe') {
        $log = Join-Path $LogFolder "patch_$Stamp.log"
        $code = Invoke-Installer -FilePath $file -Arguments "/silent /noreboot /log `"$log`" VBR_AUTO_UPGRADE=`"1`"" -Activity 'Veeam patch' -LogFolder $LogFolder
        switch ($code) {
            0 { Write-Ok 'The patch installed.' }
            3010 { Write-Ok 'The patch installed.'; $needsRestart = $true }
            default { $setupFailed = $true; Write-Warn "The patch failed (exit code $code). Its log: $log" }
        }
    }
    else {
        $answerFile = Join-Path $LogFolder "answer_$Stamp.xml"
        $image = Mount-DiskImage -ImagePath $file -StorageType ISO -PassThru
        try {
            $letter = $null
            for ($i = 0; $i -lt 20 -and -not $letter; $i++) {
                $letter = ($image | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
                if (-not $letter) { Start-Sleep -Milliseconds 500 }
            }
            if (-not $letter) { throw "The ISO $file was mounted without a drive letter." }
            $setup = "$($letter):\Setup\Silent\Veeam.Silent.Install.exe"
            if (-not (Test-Path -LiteralPath $setup -PathType Leaf)) { throw "$setup is not on this ISO: is it Veeam Backup & Replication's?" }
            $properties = [ordered]@{
                ACCEPT_EULA = '1'; ACCEPT_LICENSING_POLICY = '1'; ACCEPT_THIRDPARTY_LICENSES = '1'; ACCEPT_REQUIRED_SOFTWARE = '1'
                VBR_AUTO_UPGRADE = '1'; REBOOT_IF_REQUIRED = '0'
            }
            if ($LicenseFile) { $properties.VBR_LICENSE_FILE = (Resolve-Path -LiteralPath $LicenseFile).ProviderPath }
            if ($servicePassword) { $properties.VBR_SERVICE_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($servicePassword)) }
            New-UpgradeAnswerFile -Template "$($letter):\Setup\Silent\AnswerFiles\VBR\VbrAnswerFile_upgrade.xml" -Path $answerFile -Properties $properties
            $code = Invoke-Installer -FilePath $setup -Arguments "/AnswerFile `"$answerFile`" /SkipNetworkLogonErrors /LogFolder `"$LogFolder`"" -Activity 'Veeam setup' -LogFolder $LogFolder
            $result = Read-SetupResult -Folders @($LogFolder, (Join-Path $env:ProgramData 'Veeam\Setup\Temp')) -Since $installStart
            $resultCode = if ($result -and $null -ne $result.Code) { $result.Code } else { $null }
            if ($result) {
                $meaning = if ($null -ne $resultCode -and $script:SetupErrors.ContainsKey($resultCode)) { $script:SetupErrors[$resultCode] } else { $result.Message }
                Write-Info "Setup result$(if ($null -ne $resultCode) { " $resultCode" }): $meaning ($($result.Path))"
                if ($result.Message -and $result.Message -ne $meaning) {
                    foreach ($line in ($result.Message -split '\r?\n')) { if ($line.Trim()) { Write-Warn "Veeam says: $($line.Trim())" } }
                }
            }
            if ($code -in 3010, 3011 -or $resultCode -in 12, 13, 14) { $needsRestart = $true }
            if ($code -notin 0, 3010, 3011 -or ($null -ne $resultCode -and $resultCode -notin 0, 1, 12, 13, 14)) {
                $setupFailed = $true
                Write-Warn "Veeam's setup failed (exit code $code$(if (-not $result) { ', and it wrote no result file' })). Its logs: $LogFolder and $(Join-Path $env:ProgramData 'Veeam\Setup\Temp')"
            }
        }
        finally {
            # It may hold a password.
            Remove-Item -LiteralPath $answerFile -Force -ErrorAction SilentlyContinue
            Dismount-DiskImage -ImagePath $file -ErrorAction SilentlyContinue | Out-Null
        }
    }

    # The jobs disabled for it, enabled again, also when it failed.
    if ($script:JobsDisabled) {
        [void](Restore-VeeamJobs -LogFolder $LogFolder)
    }

    # ---- 7. Result ----
    Write-Stage 'Step 6: the build installed now'
    $after = Get-VeeamInstalledBuild
    Write-Info "Installed now: Veeam Backup & Replication $after (before: $installed)."
    $reached = if ($target) { $after -and [version]$after -ge $target.Version } else { $after -and [version]$after -gt $installed }
    $exitCode = 1
    if ($reached -and -not $setupFailed) {
        Write-Ok "Veeam Backup & Replication updated from $installed to $after in $(Format-Elapsed $installStart). The components of the backup infrastructure are upgraded once the Veeam Backup Service starts: check them in the console."
        $exitCode = 0
        if ($downloaded -and -not $KeepDownload) {
            Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
            Write-Info "Deleted the download (-KeepDownload keeps it): $file"
        }
    }
    elseif ($reached) {
        Write-Warn "The build is $after, but the setup reported an error: check its logs."
    }
    else {
        Write-Warn "Veeam Backup & Replication is still $after$(if ($target) { ", not $($target.Version)" }): the installation did not complete. Logs: $LogFolder"
    }
    if ($exitCode -ne 0 -and -not $given -and (Test-Path -LiteralPath $file -PathType Leaf)) {
        Write-Info "The download is kept, and the next run uses it: $file"
    }
    if ($needsRestart -or @(Get-PendingRestart).Count -gt 0) {
        Write-Warn 'Restart the server to finish the installation (this script never restarts it).'
    }
    if ($exitCode -ne 0) {
        try { $null = Invoke-Diagnosis -LogFolder $LogFolder -Stamp $Stamp } catch { Write-Warn "The diagnosis stopped: $($_.Exception.Message)" }
    }
    return $exitCode
}

# ----------------- Run -----------------

# Not -Silent, and someone at this computer: the log of this run opens in Notepad when it ends.
function Open-ToolLog([string]$Path) {
    if ($Silent -or -not [Environment]::UserInteractive -or -not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    try { Start-Process -FilePath (Join-Path $env:windir 'notepad.exe') -ArgumentList "`"$Path`"" } catch { }
}
if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell session (Run as Administrator).' }
    $releases = Join-Path $PSScriptRoot 'VeeamReleases.ps1'
    if (-not (Test-Path -LiteralPath $releases -PathType Leaf)) { throw 'VeeamReleases.ps1 is missing next to this script: run .\Start.ps1 -UpdateOnly.' }
    . $releases
    $logs = Join-Path $env:ProgramData 'MOSE\Update-Veeam'
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    New-Item -ItemType Directory -Path $DownloadFolder -Force | Out-Null
    $runStamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $transcript = $false
    $logFile = Join-Path $logs "Update-Veeam_$runStamp.log"
    try { Start-Transcript -LiteralPath $logFile | Out-Null; $transcript = $true } catch { }
    $exitCode = 1
    try {
        if ($Diagnose) {
            $stillDisabled = @(Read-DisabledJobs $logs)
            if ($stillDisabled.Count) {
                Write-Warn "$($stillDisabled.Count) Veeam job(s) disabled by an earlier run of this script are still disabled: $(@($stillDisabled | ForEach-Object { $_.Name }) -join ', '). Run this script without -Diagnose (it enables them first), or enable them in the console."
            }
            $null = Invoke-Diagnosis -LogFolder $logs -Stamp $runStamp
            # Offered after it: the diagnosis itself changes nothing.
            if ($script:PowerShell7Broken -and ($RepairPowerShell -or -not $Silent)) {
                Write-Stage 'PowerShell 7 does not start: its repair'
                [void](Invoke-PowerShell7Repair -LogFolder $logs)
            }
            $exitCode = 0
        }
        elseif ($RepairPowerShell) {
            Write-Stage 'PowerShell 7, which the Veeam PowerShell module of Veeam 13 needs'
            $exitCode = if (Confirm-PowerShell7 -LogFolder $logs) { 0 } else { 1 }
        }
        else { $exitCode = @(Invoke-VeeamUpdate -LogFolder $logs -Stamp $runStamp)[-1] }
    }
    catch {
        Write-Warn $_.Exception.Message
        $exitCode = 1
    }
    finally {
        # The jobs disabled for an installation that stopped on an error: enabled again all the same.
        if ($script:JobsDisabled) {
            try { if (-not (Restore-VeeamJobs -LogFolder $logs)) { $exitCode = 1 } } catch { Write-Warn "The jobs could not be enabled again: $($_.Exception.Message)" }
        }
        if ($transcript) { try { Stop-Transcript | Out-Null } catch { } }
    }
    if ($transcript) { Open-ToolLog $logFile }
    exit $exitCode
}
