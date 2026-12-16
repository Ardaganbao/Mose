<#
.SYNOPSIS
    Aggressively rebind a Windows client to WSUS, reset WU components, force scan, download, install, and report to WSUS.

.PARAMETER WsusServer
    FQDN or URL host of the WSUS server (without scheme). Not given: asked, with the WSUS server this computer is
    set to proposed (with -Silent, that one is taken, with its port and HTTPS). The Script Manager's options window
    fills it in, with its port, HTTPS and target group.

.PARAMETER Port
    Port for WSUS (default 8530 for HTTP, 8531 for HTTPS).

.PARAMETER UseSsl
    Use HTTPS (default: $false). If $true and no Port supplied, defaults to 8531.

.PARAMETER TargetGroup
    Optional WSUS client-side target group. Requires TargetGroupEnabled=1.

.PARAMETER ForceReboot
    $true: restarts the computer, in 60 seconds, when the updates need it. $false: never restarts it.
    Not given: asks at the end, when a restart is needed.

.PARAMETER NoReboot
    Never restarts the computer, as -ForceReboot $false.

.PARAMETER ResetProxy
    Resets WinHTTP proxy to direct. Useful if proxy causes WU failures.

.PARAMETER DeepReset
    Resets SoftwareDistribution and catroot2 (default: $true). Use $false to run again after error
    0x80244010: the reset deletes what the earlier scans already read from WSUS.

.PARAMETER TargetVersion
    The version of Windows to keep or bring this computer to, e.g. 'Windows 11 25H2', '22H2', or 'keep' to leave
    it and the policy as they are. Asked when not given, with the newest version the computer can take proposed.
    It replaces the target version a GPO may set (e.g. 21H2), and upgrades the computer when it is older: from
    Windows Update itself, as WSUS only offers a new version of Windows that was approved on it.

.PARAMETER Silent
    Asks nothing: the WSUS server is the one this computer is set to (unless -WsusServer), the target version is the
    one proposed (unless -TargetVersion), the fixes of Test-UpgradeReadiness.ps1 asked with [y/N] are made, and the
    computer is not restarted (unless -ForceReboot).

.NOTES
    Run as Administrator. Tested on Windows 10/11 and Server 2016+.
#>

[CmdletBinding(SupportsShouldProcess=$true)]
param(
    # Not mandatory, so that -Silent can take the one this computer is set to: asked below when not given.
    [string]$WsusServer,

    [int]$Port,

    [bool]$UseSsl = $false,

    [string]$TargetGroup,

    [bool]$ForceReboot = $false,
    [switch]$NoReboot,

    [bool]$ResetProxy = $false,

    [bool]$DeepReset = $true,

    [string]$TargetVersion,

    [switch]$Silent,

    # Set by the Script Manager: only says what this computer is set to (its WSUS server, port, HTTPS and target
    # group), to propose it in the options window. Changes nothing, and needs no administrator.
    [Parameter(DontShow)]
    [switch]$ProposedOptions
)

# The WSUS server this computer is set to (http://wsus01:8530): its address, name, port (80 or 443 when the address
# has none) and HTTPS, and its target group when one is on; else $null.
function Get-ConfiguredWsusServer {
    $policy = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue
    $url = if ($policy -and $policy.PSObject.Properties['WUServer']) { "$($policy.WUServer)".Trim() } else { '' }
    if ($url -notmatch '^(?<scheme>https?)://(?<name>[^/:\s]+)(?::(?<port>\d+))?') { return $null }
    $name = $Matches['name']
    $ssl = $Matches['scheme'] -eq 'https'
    $port = if ($Matches['port']) { [int]$Matches['port'] } elseif ($ssl) { 443 } else { 80 }
    $group = ''
    if ($policy.PSObject.Properties['TargetGroupEnabled'] -and "$($policy.TargetGroupEnabled)" -eq '1' -and $policy.PSObject.Properties['TargetGroup']) {
        $group = "$($policy.TargetGroup)".Trim()
    }
    [pscustomobject]@{ Url = $url; Name = $name; Port = $port; Ssl = $ssl; TargetGroup = $group }
}

# For the Script Manager's options window: what this computer is set to, proposed there.
if ($ProposedOptions) {
    Set-StrictMode -Off
    $configured = Get-ConfiguredWsusServer
    if (-not $configured) {
        return [pscustomobject]@{ Options = @{}; Note = 'This computer is set to no WSUS server.' }
    }
    $options = [ordered]@{ WsusServer = $configured.Name; Port = $configured.Port; UseSsl = $configured.Ssl }
    if ($configured.TargetGroup) { $options.TargetGroup = $configured.TargetGroup }
    return [pscustomobject]@{
        Options = $options
        Note    = "This computer is set to the WSUS server $($configured.Url)$(if ($configured.TargetGroup) { ", target group $($configured.TargetGroup)" }): proposed below."
    }
}

# region Helpers
function Assert-Admin {
    $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { throw "Run this script from an elevated PowerShell session (Run as Administrator)." }
}

function Write-Stage($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Info($msg)  { Write-Host "[*] $msg" -ForegroundColor Gray }
function Write-Warn($msg)  { Write-Host "[!] $msg" -ForegroundColor Yellow }
function Write-Ok($msg)    { Write-Host "[✓] $msg" -ForegroundColor Green }
function Write-Err($msg)   { Write-Host "[✗] $msg" -ForegroundColor Red }

# Starts a scheduled task of Windows Update. Some are missing, or can't be started by hand, depending on the
# version of Windows: the scan doesn't need them, so the error of schtasks is not shown.
function Start-UpdateTask($name) {
    $ErrorActionPreference = 'SilentlyContinue'
    schtasks.exe /Run /TN $name 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Info "Scheduled task started: $name" }
    else { Write-Info "Scheduled task not available on this Windows, skipped: $name" }
}


# ----------------- Windows version -----------------
# The target version of Windows, and why a version is not ready with its solution and fixes: Test-UpgradeReadiness.ps1,
# next to this script (also a tool of its own). Its param block sets $Silent here: given on, so it stays this one's.
$readinessScript = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'Test-UpgradeReadiness.ps1' } else { '' }
if ($readinessScript -and (Test-Path -LiteralPath $readinessScript)) { . $readinessScript -Silent:$Silent }

# The update of a new version of Windows ("Windows 11, version 25H2", "Feature update to Windows 10, version 22H2"):
# only the chosen target installs one.
function Test-WindowsUpgrade($Update) { return "$($Update.Title)" -match 'Windows \d{2}, version \d{2}H[12]' }

# A search, download or installation with its progress (Invoke-UpdateJob of Test-UpgradeReadiness.ps1), else as before.
function Invoke-WithProgress($Worker, [string]$Kind, [string]$Activity, [string]$Criteria) {
    if (Get-Command Invoke-UpdateJob -ErrorAction SilentlyContinue) { return Invoke-UpdateJob -Worker $Worker -Kind $Kind -Activity $Activity -Criteria $Criteria }
    switch ($Kind) {
        'Search' { return $Worker.Search($Criteria) }
        'Download' { return $Worker.Download() }
        'Install' { return $Worker.Install() }
    }
}
Assert-Admin
$ErrorActionPreference = 'Stop'
if ($NoReboot -and $ForceReboot) { throw "-ForceReboot and -NoReboot don't go together." }

# The WSUS server: -WsusServer, else the one this computer is set to, taken with -Silent and proposed otherwise.
if (-not $WsusServer) {
    $configured = Get-ConfiguredWsusServer
    if ($configured) {
        Write-Info "This computer is set to the WSUS server $($configured.Url)$(if ($configured.TargetGroup) { ", target group $($configured.TargetGroup)" })."
    }
    $answer = ''
    if (-not $Silent) {
        $answer = "$(Read-Host -Prompt "WSUS server, without http://$(if ($configured) { " (Enter: $($configured.Name), as now)" })")".Trim() -replace '^https?://', '' -replace '[/\s]+$', ''
    }
    if ($answer) {
        $WsusServer = $answer
    }
    elseif ($configured) {
        $WsusServer = $configured.Name
        if (-not $Port -and $configured.Port) { $Port = $configured.Port }
        if (-not $PSBoundParameters.ContainsKey('UseSsl')) { $UseSsl = $configured.Ssl }
        Write-Info "WSUS server this computer is set to: $($configured.Url)$(if ($Silent) { ' (-Silent)' })"
    }
    elseif ($Silent) {
        throw "This computer is set to no WSUS server: give it with -WsusServer."
    }
    else {
        throw "No WSUS server given."
    }
}

# Create a transcript/log
$logRoot = Join-Path $env:ProgramData "WSUS-Force"
if (-not (Test-Path $logRoot)) { New-Item -ItemType Directory -Path $logRoot | Out-Null }
$logFile = Join-Path $logRoot ("WSUS-Force_{0:yyyyMMdd_HHmmss}.log" -f (Get-Date))
Start-Transcript -Path $logFile | Out-Null

# Not -Silent, and someone at this computer: the log of this run opens in Notepad when it ends.
function Open-ToolLog([string]$Path) {
    if ($Silent -or -not [Environment]::UserInteractive -or -not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    try { Start-Process -FilePath (Join-Path $env:windir 'notepad.exe') -ArgumentList "`"$Path`"" } catch { }
}

try {
    # Target version of Windows (asked first, before the long steps)
    Write-Stage "Windows version"
    $currentWindows = $null
    $windowsTarget = $null
    if (Get-Command Read-WindowsTarget -ErrorAction SilentlyContinue) {
        $currentWindows = Get-WindowsVersionInfo
        Write-Info "This computer: $($currentWindows.Caption), version $($currentWindows.Version) (build $($currentWindows.Build))"
        $windowsTarget = Read-WindowsTarget -Current $currentWindows -Given $TargetVersion -Silent:$Silent
        if ($windowsTarget) { Set-WindowsTarget $windowsTarget } else { Write-Info "Target version left as it is." }
    }
    else {
        Write-Warn "Test-UpgradeReadiness.ps1 is not next to this script: the target version of Windows is left as it is."
    }

    Write-Stage "Input normalization"
    if (-not $Port) {
        $Port = if ($UseSsl) { 8531 } else { 8530 }
    }
    $scheme = if ($UseSsl) { 'https' } else { 'http' }
    $wuUrl  = "$($scheme)://$WsusServer`:$Port"
    Write-Info "WSUS URL will be: $wuUrl"

    # region Stop update services and prepare reset
    Write-Stage "Stopping services and preparing reset"
    $services = @('wuauserv','bits','cryptsvc','trustedinstaller')
    foreach ($svc in $services) {
        try {
            $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
            if ($s -and $s.Status -ne 'Stopped') {
                Write-Info "Stopping service: $svc"
                Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
                $s.WaitForStatus('Stopped','00:00:25')
            }
        } catch { Write-Warn "Could not stop $($svc): $($_.Exception.Message)" }
    }

    if ($ResetProxy) {
        Write-Info "Resetting WinHTTP proxy"
        & netsh winhttp reset proxy | Out-Null
    }

    # Clear SusClientId (forces re-registration with WSUS)
    #Write-Info "Clearing SusClientId/PingID to force re-registration"
    #$wuKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate"
    #foreach ($name in @('SusClientId','SusClientIdValidation','AccountDomainSid','PingID')) {
    #    if (Get-ItemProperty -Path $wuKey -Name $name -ErrorAction SilentlyContinue) {
    #        Remove-ItemProperty -Path $wuKey -Name $name -ErrorAction SilentlyContinue
    #    }
    #}

    # Reset SoftwareDistribution and catroot2
    $sd = Join-Path $env:windir "SoftwareDistribution"
    $cr = Join-Path $env:windir "System32\catroot2"

    $resetPaths = @()
    if ($DeepReset) { $resetPaths = @($sd,$cr) } else { Write-Info "Keeping SoftwareDistribution and catroot2 (DeepReset is off)" }
    foreach ($path in $resetPaths) {
        if (Test-Path $path) {
            $bak = "$path.bak_{0:yyyyMMdd_HHmmss}" -f (Get-Date)
            Write-Info "Resetting $path -> $bak"
            try {
                Rename-Item -Path $path -NewName $bak -ErrorAction SilentlyContinue
            } catch {
                Write-Warn "Rename failed, attempting delete of contents"
                Get-ChildItem -Path $path -Recurse -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
    # endregion

    # region Configure WSUS policy (Local Policy via registry)
    Write-Stage "Configuring WSUS policy (local machine)"
    $polRoot = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
    $auKey   = Join-Path $polRoot "AU"
    if (-not (Test-Path $polRoot)) { New-Item -Path $polRoot -Force | Out-Null }
    if (-not (Test-Path $auKey))   { New-Item -Path $auKey -Force   | Out-Null }

    New-ItemProperty -Path $polRoot -Name WUServer       -PropertyType String -Value $wuUrl -Force | Out-Null
    New-ItemProperty -Path $polRoot -Name WUStatusServer -PropertyType String -Value $wuUrl -Force | Out-Null
    New-ItemProperty -Path $auKey   -Name UseWUServer    -PropertyType DWord  -Value 1 -Force | Out-Null

    if ($TargetGroup) {
        New-ItemProperty -Path $polRoot -Name TargetGroup        -PropertyType String -Value $TargetGroup -Force | Out-Null
        New-ItemProperty -Path $polRoot -Name TargetGroupEnabled -PropertyType DWord  -Value 1 -Force | Out-Null
    }

    # Aggressive AU options: auto download + schedule install, frequent detection
    # AUOptions = 4 (Auto download & schedule install)
    New-ItemProperty -Path $auKey -Name AUOptions                   -PropertyType DWord -Value 4 -Force | Out-Null
    New-ItemProperty -Path $auKey -Name DetectionFrequencyEnabled   -PropertyType DWord -Value 1 -Force | Out-Null
    New-ItemProperty -Path $auKey -Name DetectionFrequency          -PropertyType DWord -Value 1 -Force | Out-Null  # every 1 hour
    # Respect logged-on users by default; change to 0 to allow forced reboot even if someone is logged in
    New-ItemProperty -Path $auKey -Name NoAutoRebootWithLoggedOnUsers -PropertyType DWord -Value ($(if ($ForceReboot) {0}else{1})) -Force | Out-Null

    Write-Ok "WSUS policy written. (Local GP may be overridden by domain GPO on next refresh.)"
    # endregion

    # region Restart services
    Write-Stage "Starting services"
    foreach ($svc in @('cryptsvc','bits','wuauserv','trustedinstaller')) {
        try {
            Write-Info "Starting service: $svc"
            Start-Service -Name $svc -ErrorAction SilentlyContinue
            (Get-Service $svc).WaitForStatus('Running','00:00:25')
        } catch { Write-Warn "Could not start $($svc): $($_.Exception.Message)" }
    }
    # endregion

    # region Trigger detection + reporting (multiple methods for immediacy)
    Write-Stage "Triggering scan + report (multiple methods)"

    # Scheduled tasks (Update Orchestrator)
    $tasks = @(
        "\Microsoft\Windows\UpdateOrchestrator\Schedule Scan",
        "\Microsoft\Windows\UpdateOrchestrator\USO_UxBroker_ReadyToReboot", # may not exist
        "\Microsoft\Windows\WindowsUpdate\Scheduled Start",                 # may not exist
        "\Microsoft\Windows\WindowsUpdate\Automatic App Update"            # Store app updates
    )
    foreach ($t in $tasks) { Start-UpdateTask $t }

    # WUA legacy triggers (still useful for WSUS reporting)
    foreach ($arg in @('/resetauthorization /detectnow','/reportnow')) {
        try {
            Write-Info "wuauclt $arg"
            Start-Process -FilePath "$env:SystemRoot\System32\wuauclt.exe" -ArgumentList $arg -WindowStyle Hidden -ErrorAction SilentlyContinue
        } catch { Write-Warn "wuauclt $arg failed: $($_.Exception.Message)" }
    }

    # USO Client triggers (Windows 10/11)
    $uso = Join-Path $env:SystemRoot "System32\UsoClient.exe"
    if (Test-Path $uso) {
        foreach ($arg in @('StartScan','StartDownload','StartInstall')) {
            try {
                Write-Info "UsoClient $arg"
                Start-Process -FilePath $uso -ArgumentList $arg -WindowStyle Hidden -ErrorAction SilentlyContinue
            } catch { Write-Warn "UsoClient $arg failed: $($_.Exception.Message)" }
        }
    } else {
        Write-Warn "UsoClient.exe not found (older OS?)."
    }
    # endregion

    # region COM-based search, download, and install (most reliable, WSUS-aware)
    Write-Stage "Searching, downloading, and installing updates via COM (WSUS-aware)"
    $session   = New-Object -ComObject Microsoft.Update.Session
    $searcher  = $session.CreateUpdateSearcher()
    $criteria  = "IsInstalled=0 and IsHidden=0"
    Write-Info "Searching for updates: $criteria"
    # After the reset, the first scan reads the whole WSUS catalog again, which can take more than the 200
    # calls to the server Windows allows per scan (0x80244010). What was read is kept, so the next scan goes
    # on from there.
    $maxScans = 10
    $searchRes = $null
    for ($scan = 1; $null -eq $searchRes; $scan++) {
        try {
            $searchRes = Invoke-WithProgress -Worker $searcher -Kind Search -Activity "Searching WSUS for updates (scan $scan)" -Criteria $criteria
        } catch {
            if (('{0:X8}' -f $_.Exception.GetBaseException().HResult) -ne '80244010') { throw }
            if ($scan -ge $maxScans) {
                Write-Warn "Still too many calls to WSUS (0x80244010) after $maxScans scans. Run this again with -DeepReset `$false to go on from here. If it never ends, the problem is on the WSUS server: https://support.microsoft.com/help/5121986"
                throw
            }
            Write-Warn "Scan $scan of $maxScans stopped at the limit of calls to WSUS (0x80244010): scanning again from where it stopped"
            Start-Sleep -Seconds 15
        }
    }

    if ($searchRes.Updates.Count -eq 0) {
        Write-Ok "No updates found."
    } else {
        Write-Info ("Found {0} update(s)." -f $searchRes.Updates.Count)

        # Download missing payloads
        $toDownload = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $searchRes.Updates) {
            # A new version of Windows only as the target version, below.
            if (-not $u.IsDownloaded -and -not (Test-WindowsUpgrade $u)) { [void]$toDownload.Add($u) }
        }
        if ($toDownload.Count -gt 0) {
            Write-Info ("Downloading {0} update(s)..." -f $toDownload.Count)
            $downloader = $session.CreateUpdateDownloader()
            $downloader.Updates = $toDownload
            $dlResult = Invoke-WithProgress -Worker $downloader -Kind Download -Activity ("Downloading {0} update(s)" -f $toDownload.Count)
            Write-Info ("Download Result: {0}" -f $dlResult.ResultCode)
        } else {
            Write-Info "All updates already downloaded."
        }

        # Install all applicable updates (downloaded or ready)
        $toInstall = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $searchRes.Updates) {
            if (-not $u.IsInstalled -and -not (Test-WindowsUpgrade $u)) { [void]$toInstall.Add($u) }
        }

        if ($toInstall.Count -gt 0) {
            Write-Info ("Installing {0} update(s)..." -f $toInstall.Count)
            $installer = $session.CreateUpdateInstaller()
            $installer.ForceQuiet = $true
            $installer.Updates = $toInstall
            $instResult = Invoke-WithProgress -Worker $installer -Kind Install -Activity ("Installing {0} update(s)" -f $toInstall.Count)
            Write-Info ("Install Result: {0}" -f $instResult.ResultCode)

            if ($instResult.RebootRequired) {
                Write-Warn "Reboot is required."
            } else {
                Write-Ok "No reboot required."
            }
        } else {
            Write-Ok "Nothing to install."
        }
    }
    # endregion

    # region Force WSUS report again
    Write-Stage "Forcing WSUS status reporting"
    try { Start-Process -FilePath "$env:SystemRoot\System32\wuauclt.exe" -ArgumentList '/reportnow' -WindowStyle Hidden -ErrorAction SilentlyContinue } catch {}
    Start-Sleep -Seconds 5
    try { Start-Process -FilePath "$env:SystemRoot\System32\wuauclt.exe" -ArgumentList '/detectnow' -WindowStyle Hidden -ErrorAction SilentlyContinue } catch {}
    # endregion

    # New version of Windows, when the target is newer: from Windows Update itself
    if ($windowsTarget) { Install-WindowsUpgrade -Target $windowsTarget -Current $currentWindows -Session $session -Found $(if ($searchRes) { $searchRes.Updates }) }

    # region Summarize and optional reboot
    Write-Stage "Final status"
    # Generate WindowsUpdate.log (ETW merge) for modern Windows
    try {
        $wuLog = Join-Path $logRoot ("WindowsUpdate_{0:yyyyMMdd_HHmmss}.log" -f (Get-Date))
        Get-WindowsUpdateLog -LogPath $wuLog -ErrorAction SilentlyContinue | Out-Null
        Write-Info "WindowsUpdate.log generated: $wuLog"
    } catch { Write-Warn "Could not generate WindowsUpdate.log (Get-WindowsUpdateLog not available/failed)." }

    # Check reboot required via registry and PendingFileRenameOperations
    $rebootRequired = $false
    $pending1 = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"
    $pending2 = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager"
    if (Test-Path $pending1) { $rebootRequired = $true }
    try {
        $pfr = (Get-ItemProperty -Path $pending2 -Name PendingFileRenameOperations -ErrorAction SilentlyContinue)
        if ($pfr) { $rebootRequired = $true }
    } catch {}

    # A TPM prepared needs a restart; a disk converted to GPT must not start again before the firmware is UEFI.
    if ($UpgradeState -and $UpgradeState.RestartNeeded) { $rebootRequired = $true }
    $firmwareFirst = $UpgradeState -and $UpgradeState.FirmwareChangeNeeded
    if ($firmwareFirst) { Write-Warn "Not restarted: switch the firmware to UEFI (and turn Secure Boot on) first, or Windows will not start." }

    # -ForceReboot restarts, -NoReboot (or -ForceReboot $false) doesn't; without either, the question is asked
    # (with -Silent, not restarted).
    $restart = $false
    if ($rebootRequired -and -not $firmwareFirst -and -not $NoReboot -and -not ($PSBoundParameters.ContainsKey('ForceReboot') -and -not $ForceReboot)) {
        $restart = $ForceReboot -or (-not $Silent -and ("$(Read-Host -Prompt 'A restart is needed to finish. Restart in 60 seconds? [y/N]')".Trim() -match '^(y|yes|o|oui)$'))
    }
    if ($restart) {
        Write-Warn "Rebooting in 60 seconds to complete update installation..."
        shutdown.exe /r /t 60 /c "Updates installed—system will reboot to complete installation." /f
    } elseif ($rebootRequired) {
        Write-Warn "A reboot is required to complete installation. Reboot when ready."
    } else {
        Write-Ok "No reboot pending."
    }
    # endregion

    Write-Ok "Completed. Log: $logFile"
}
catch {
    Write-Err "Failed: $($_.Exception.Message)"
    throw
}
finally {
    Stop-Transcript | Out-Null
    Open-ToolLog $logFile
}
