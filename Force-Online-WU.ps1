<#
.SYNOPSIS
  Aggressively switch a Windows client to ONLINE updates (Microsoft/Windows Update),
  reset WU components, force scan, download, install, and log results.

.PARAMETER IncludeMicrosoftUpdate
  Also register the Microsoft Update service (for Office/other MS products). Default: $true.

.PARAMETER ResetProxy
  Resets WinHTTP proxy to direct. Useful when a stale proxy breaks updates.

.PARAMETER DeepReset
  Stops services and resets SoftwareDistribution and catroot2 (safe but disruptive). Default: $true.

.PARAMETER ForceReboot
  $true: restarts the computer, in 60 seconds, when the updates need it. $false: never restarts it.
  Not given: asks at the end, when a restart is needed.

.PARAMETER NoReboot
  Never restarts the computer, as -ForceReboot $false.

.PARAMETER TargetVersion
  The version of Windows to keep or bring this computer to, e.g. 'Windows 11 25H2', '22H2', or 'keep' to leave
  it and the policy as they are. Asked when not given, with the newest version the computer can take proposed.
  It replaces the target version a GPO may set (e.g. 21H2), and upgrades the computer when it is older.

.NOTES
  - Run as Administrator.
  - Tested on Windows 10/11 and Server 2016+.
  - This intentionally disables WSUS client settings on the local machine (registry policy).
#>
[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [bool]$IncludeMicrosoftUpdate = $true,
    [bool]$ResetProxy = $false,
    [bool]$DeepReset = $true,
    [bool]$ForceReboot = $false,
    [switch]$NoReboot,
    [string]$TargetVersion
)

# ----------------- Helpers -----------------
function Assert-Admin {
    $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { throw "Run this script from an elevated PowerShell session (Run as Administrator)." }
}
function Write-Stage($msg){ Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Info($msg) { Write-Host "[*] $msg" -ForegroundColor Gray }
function Write-Warn($msg) { Write-Host "[!] $msg" -ForegroundColor Yellow }
function Write-Ok($msg)   { Write-Host "[✓] $msg" -ForegroundColor Green }
function Write-Err($msg)  { Write-Host "[✗] $msg" -ForegroundColor Red }

# Starts a scheduled task of Windows Update. Some are missing, or can't be started by hand, depending on the
# version of Windows: the scan doesn't need them, so the error of schtasks is not shown.
function Start-UpdateTask($name) {
    $ErrorActionPreference = 'SilentlyContinue'
    schtasks.exe /Run /TN $name 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Info "Scheduled task started: $name" }
    else { Write-Info "Scheduled task not available on this Windows, skipped: $name" }
}

# ----------------- Windows version -----------------
# The versions offered as the target, newest first: add a new one when Microsoft releases it. -TargetVersion
# can also give another one.
$windowsVersions = [ordered]@{ 'Windows 11' = @('26H2', '25H2'); 'Windows 10' = @('22H2') }
# Where a GPO, or this script, keeps Windows on a version: TargetReleaseVersion, ProductVersion, TargetReleaseVersionInfo.
$targetPolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'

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

# What the menu says of a version: the one the computer has, an older one, or whether Windows found it ready for it.
function Get-TargetNote($Current, $Choice) {
    $order = Compare-WindowsVersion $Current $Choice
    if ($order -eq 0) { return 'the version it has' }
    if ($order -gt 0) { return 'older than the version it has: Windows does not go back' }
    if ($Choice.Product -ne 'Windows 10') { return Get-UpgradeReadiness $Choice.Version }
    return ''
}

# Windows' own check of whether this computer can take a version of Windows 11 (or later), as PC Health Check shows it.
function Get-UpgradeReadiness([string]$Version) {
    $root = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\TargetVersionUpgradeExperienceIndicators'
    $key = @(Get-ChildItem -Path $root -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match "^[A-Z]{2}$Version$" }) | Select-Object -First 1
    if (-not $key) { return 'not checked by Windows yet' }
    $values = Get-ItemProperty -Path $key.PSPath
    if ("$($values.UpgEx)" -eq 'Green') { return 'ready' }
    if ("$($values.UpgEx)" -eq 'Yellow') { return 'ready, with warnings' }
    $reasons = @($values.RedReason | Where-Object { $_ -and $_ -ne 'None' }) -join ', '
    return "not ready$(if ($reasons) { ": $reasons" })"
}

# The target version: -TargetVersion, else asked, with the newest version the computer can take proposed.
# $null: leave the version and the policy as they are.
function Read-WindowsTarget($Current, [string]$Given) {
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
        return $target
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
        Write-Info "This script knows no version of $($Current.Product) yet: add them to `$windowsVersions at its start. The target version is left as it is."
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

# The update of a new version of Windows ("Windows 11, version 25H2", "Feature update to Windows 10, version 22H2"):
# only the chosen target installs one.
function Test-WindowsUpgrade($Update) { return "$($Update.Title)" -match 'Windows 1[01], version \d{2}H[12]' }

function New-UpdateCollection { New-Object -ComObject Microsoft.Update.UpdateColl }

# Installs the target version from Windows Update itself, when the computer has an older one. On a WSUS computer
# too: WSUS only offers a new version of Windows that was approved on it.
function Install-WindowsUpgrade($Target, $Current, $Session) {
    if (-not $Target -or (Compare-WindowsVersion $Current $Target) -ge 0) { return }
    Write-Stage "Upgrading to $($Target.Product) $($Target.Version)"
    $wanted = [regex]::Escape("$($Target.Product), version $($Target.Version)")
    $offer = $null
    try {
        $searcher = $Session.CreateUpdateSearcher()
        $searcher.ServerSelection = 2
        Write-Info "Searching Windows Update for $($Target.Product) $($Target.Version)"
        $offer = @($searcher.Search('IsInstalled=0 and IsHidden=0').Updates | Where-Object { "$($_.Title)" -match $wanted }) | Select-Object -First 1
    }
    catch {
        Write-Warn "Windows Update could not be searched for the new version: $($_.Exception.Message)"
    }
    if (-not $offer) {
        Write-Warn "Windows Update does not offer $($Target.Product) $($Target.Version) to this computer (not ready for it, held back by Microsoft, or the policy not read yet). To upgrade anyway: mount its ISO and run setup.exe /auto upgrade /dynamicupdate disable /eula accept"
        return
    }
    try {
        if (-not $offer.EulaAccepted) { $offer.AcceptEula() }
        $updates = New-UpdateCollection
        [void]$updates.Add($offer)
        Write-Info "Downloading $($offer.Title): several GB, it can take a while"
        $downloader = $Session.CreateUpdateDownloader()
        $downloader.Updates = $updates
        Write-Info ("Download Result: {0}" -f $downloader.Download().ResultCode)
        Write-Info "Installing $($offer.Title): it can take an hour, and needs restarts after"
        $installer = $Session.CreateUpdateInstaller()
        $installer.ForceQuiet = $true
        $installer.Updates = $updates
        $result = $installer.Install()
        Write-Info ("Install Result: {0}" -f $result.ResultCode)
        if ($result.ResultCode -in 2, 3) { Write-Ok "$($Target.Product) $($Target.Version) installed: it is finished at the next restart." }
        else { Write-Warn "$($Target.Product) $($Target.Version) was not installed (result $($result.ResultCode)). Try setup.exe from its ISO, which says why." }
    }
    catch {
        Write-Warn "$($Target.Product) $($Target.Version) could not be installed: $($_.Exception.Message)"
    }
}

$ErrorActionPreference = 'Stop'
Assert-Admin
if ($NoReboot -and $ForceReboot) { throw "-ForceReboot and -NoReboot don't go together." }

# Log folder + transcript
$logRoot = Join-Path $env:ProgramData "WU-Force-Online"
if (-not (Test-Path $logRoot)) { New-Item -ItemType Directory -Path $logRoot | Out-Null }
$logFile = Join-Path $logRoot ("WU-Force-Online_{0:yyyyMMdd_HHmmss}.log" -f (Get-Date))
Start-Transcript -Path $logFile | Out-Null

try {
    # ----------------- Target version of Windows (asked first, before the long steps) -----------------
    Write-Stage "Windows version"
    $currentWindows = Get-WindowsVersionInfo
    Write-Info "This computer: $($currentWindows.Caption), version $($currentWindows.Version) (build $($currentWindows.Build))"
    $windowsTarget = Read-WindowsTarget -Current $currentWindows -Given $TargetVersion
    if ($windowsTarget) { Set-WindowsTarget $windowsTarget } else { Write-Info "Target version left as it is." }

    # ----------------- Stop services (if deep reset) -----------------
    if ($DeepReset) {
        Write-Stage "Stopping update-related services"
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
    }

    # ----------------- Optional proxy reset -----------------
    if ($ResetProxy) {
        Write-Stage "Resetting WinHTTP proxy to direct"
        & netsh winhttp reset proxy | Out-Null
    }

    # ----------------- Remove/disable WSUS policy -----------------
    Write-Stage "Removing WSUS policy (switching to ONLINE updates)"
    $polRoot = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
    $auKey   = Join-Path $polRoot "AU"

    # Set UseWUServer=0 and remove WSUS server URLs if present
    if (Test-Path $auKey) {
        New-ItemProperty -Path $auKey -Name UseWUServer -PropertyType DWord -Value 0 -Force | Out-Null
    } else {
        New-Item -Path $auKey -Force | Out-Null
        New-ItemProperty -Path $auKey -Name UseWUServer -PropertyType DWord -Value 0 -Force | Out-Null
    }

    foreach ($name in @('WUServer','WUStatusServer','TargetGroup','TargetGroupEnabled')) {
        if (Get-ItemProperty -Path $polRoot -Name $name -ErrorAction SilentlyContinue) {
            Remove-ItemProperty -Path $polRoot -Name $name -ErrorAction SilentlyContinue
        }
    }

    # ----------------- Deep component reset (optional) -----------------
    if ($DeepReset) {
        Write-Stage "Resetting SoftwareDistribution and catroot2"
        $sd = Join-Path $env:windir "SoftwareDistribution"
        $cr = Join-Path $env:windir "System32\catroot2"

        foreach ($path in @($sd,$cr)) {
            if (Test-Path $path) {
                $bak = "$path.bak_{0:yyyyMMdd_HHmmss}" -f (Get-Date)
                Write-Info "Resetting $path -> $bak"
                try   { Rename-Item -Path $path -NewName $bak -ErrorAction SilentlyContinue }
                catch {
                    Write-Warn "Rename failed, attempting delete of contents"
                    Get-ChildItem -Path $path -Recurse -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }

    # ----------------- Start services -----------------
    Write-Stage "Starting services"
    foreach ($svc in @('cryptsvc','bits','wuauserv','trustedinstaller')) {
        try {
            Write-Info "Starting service: $svc"
            Start-Service -Name $svc -ErrorAction SilentlyContinue
            (Get-Service $svc).WaitForStatus('Running','00:00:25')
        } catch { Write-Warn "Could not start $($svc): $($_.Exception.Message)" }
    }

    # ----------------- Register Microsoft Update (optional) -----------------
    if ($IncludeMicrosoftUpdate) {
        Write-Stage "Ensuring Microsoft Update service is registered"
        try {
            $svcManager = New-Object -ComObject Microsoft.Update.ServiceManager
            # 7 = AlwaysRegisterService, registers "Microsoft Update" if missing
            $null = $svcManager.AddService2('7971f918-a847-4430-9279-4a52d1efe18d', 7, '')
            Write-Ok "Microsoft Update service registered (Office/other MS products included)."
        } catch {
            Write-Warn "Failed to register Microsoft Update service: $($_.Exception.Message)"
        }
    } else {
        Write-Info "Using Windows Update only (no Microsoft Update catalog)."
    }

    # ----------------- Trigger scans via tasks/clients -----------------
    Write-Stage "Triggering detection via scheduled tasks / clients"
    $tasks = @(
        "\Microsoft\Windows\UpdateOrchestrator\Schedule Scan",
        "\Microsoft\Windows\WindowsUpdate\Scheduled Start",
        "\Microsoft\Windows\WindowsUpdate\Automatic App Update"
    )
    foreach ($t in $tasks) { Start-UpdateTask $t }

    $uso = Join-Path $env:SystemRoot "System32\UsoClient.exe"
    if (Test-Path $uso) {
        foreach ($arg in @('StartScan','StartDownload','StartInstall')) {
            try {
                Write-Info "UsoClient $arg"
                Start-Process -FilePath $uso -ArgumentList $arg -WindowStyle Hidden -ErrorAction SilentlyContinue
            } catch { Write-Warn "UsoClient $arg failed: $($_.Exception.Message)" }
        }
    }

    # ----------------- COM-based search, download, install -----------------
    Write-Stage "Searching, downloading, and installing updates (ONLINE)"
    $session  = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    # By default, with WSUS disabled, this targets Windows/Microsoft Update online
    $criteria = "IsInstalled=0 and IsHidden=0"
    Write-Info "Searching for updates: $criteria"
    $searchRes = $searcher.Search($criteria)

    if ($searchRes.Updates.Count -eq 0) {
        Write-Ok "No updates found."
    } else {
        Write-Info ("Found {0} update(s)." -f $searchRes.Updates.Count)

        # Download
        $toDownload = New-Object -ComObject Microsoft.Update.UpdateColl
        # A new version of Windows only as the target version, below.
        foreach ($u in $searchRes.Updates) { if (-not $u.IsDownloaded -and -not (Test-WindowsUpgrade $u)) { [void]$toDownload.Add($u) } }

        if ($toDownload.Count -gt 0) {
            Write-Info ("Downloading {0} update(s)..." -f $toDownload.Count)
            $downloader = $session.CreateUpdateDownloader()
            $downloader.Updates = $toDownload
            $dlResult = $downloader.Download()
            Write-Info ("Download Result: {0}" -f $dlResult.ResultCode)
        } else {
            Write-Info "All updates already downloaded."
        }

        # Install
        $toInstall = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $searchRes.Updates) { if (-not $u.IsInstalled -and -not (Test-WindowsUpgrade $u)) { [void]$toInstall.Add($u) } }
        if ($toInstall.Count -gt 0) {
            Write-Info ("Installing {0} update(s)..." -f $toInstall.Count)
            $installer = $session.CreateUpdateInstaller()
            $installer.ForceQuiet = $true
            $installer.Updates = $toInstall
            $instResult = $installer.Install()
            Write-Info ("Install Result: {0}" -f $instResult.ResultCode)
            if ($instResult.RebootRequired) { Write-Warn "Reboot is required." } else { Write-Ok "No reboot required." }
        } else {
            Write-Ok "Nothing to install."
        }
    }

    # ----------------- New version of Windows, when the target is newer -----------------
    Install-WindowsUpgrade -Target $windowsTarget -Current $currentWindows -Session $session

    # ----------------- Finalization & optional reboot -----------------
    Write-Stage "Final status"
    try {
        $wuLog = Join-Path $logRoot ("WindowsUpdate_{0:yyyyMMdd_HHmmss}.log" -f (Get-Date))
        Get-WindowsUpdateLog -LogPath $wuLog -ErrorAction SilentlyContinue | Out-Null
        Write-Info "WindowsUpdate.log generated: $wuLog"
    } catch { Write-Warn "Could not generate WindowsUpdate.log (Get-WindowsUpdateLog not available/failed)." }

    $rebootRequired = $false
    $pending1 = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"
    $pending2 = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager"
    if (Test-Path $pending1) { $rebootRequired = $true }
    try {
        $pfr = (Get-ItemProperty -Path $pending2 -Name PendingFileRenameOperations -ErrorAction SilentlyContinue)
        if ($pfr) { $rebootRequired = $true }
    } catch {}

    # -ForceReboot restarts, -NoReboot (or -ForceReboot $false) doesn't; without either, the question is asked.
    $restart = $false
    if ($rebootRequired -and -not $NoReboot -and -not ($PSBoundParameters.ContainsKey('ForceReboot') -and -not $ForceReboot)) {
        $restart = $ForceReboot -or ("$(Read-Host -Prompt 'A restart is needed to finish. Restart in 60 seconds? [y/N]')".Trim() -match '^(y|yes|o|oui)$')
    }
    if ($restart) {
        Write-Warn "Rebooting in 60 seconds to complete update installation..."
        shutdown.exe /r /t 60 /c "Updates installed—system will reboot to complete installation." /f
    } elseif ($rebootRequired) {
        Write-Warn "A reboot is required to complete installation. Reboot when ready."
    } else {
        Write-Ok "No reboot pending."
    }

    Write-Ok "Completed. Log: $logFile"
}
catch {
    Write-Err "Failed: $($_.Exception.Message)"
    throw
}
finally {
    Stop-Transcript | Out-Null
}