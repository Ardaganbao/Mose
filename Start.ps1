[CmdletBinding()]
param(
    [Parameter()]
    [string]$Owner = "Ardaganbao",

    [Parameter()]
    [string]$Repository = "Mose",

    # Branch, tag or commit to update to, e.g. -Version v1.0.0-rc.1. The next run without it goes back to main.
    [Parameter()]
    [Alias("Version")]
    [string]$Branch = "main",

    # Where the one-liner installs the scripts.
    [Parameter()]
    [string]$InstallPath = (Join-Path $HOME "Mose"),

    [Parameter()]
    [switch]$SkipUpdate,

    # Ask for a new GitHub token (e.g. when the old one expired) and save it for later runs.
    [Parameter()]
    [switch]$SaveToken,

    # Save this GitHub token for later runs instead of asking for it (e.g. when installing many computers).
    [Parameter()]
    [string]$GitHubToken,

    # Only update the files; don't run any script.
    [Parameter()]
    [switch]$UpdateOnly,

    # When the run ends, also when it fails: delete what MOSE downloaded or made here to work (its scripts, Start.ps1
    # included, settings, GitHub token, caches, temporary files and a Veeam download), and keep only the results: the
    # reports, the debug logs, the audits, the exports and the tools' logs. A run that ends without it (a crash, its
    # window closed, a restart) is cleaned at the next start of Windows. The client's configuration and passwords,
    # in this Windows user's vault, are kept: the one-liner installs and runs it again as before.
    [Parameter()]
    [switch]$AutoClean,

    # Download these tools, with the files they need, when they are not here yet: a tool is only downloaded where
    # it is used (its switch, e.g. -UpdateVeeam, does the same), e.g. -Tool Update-Veeam.ps1 -UpdateOnly. The
    # Script Manager uses it the first time a tool is started there.
    [Parameter()]
    [string[]]$Tool,

    # Open Manager.ps1 after updating instead of running the scripts; with -Keeper, the Keeper window;
    # with -Audit, the audit window.
    [Parameter()]
    [switch]$Gui,

    # Enter or change the client of this computer (servers and credentials) after updating.
    [Parameter()]
    [switch]$Configure,

    # Preview the report with sample data after updating: no server is contacted.
    [Parameter()]
    [switch]$DryRun,

    # Run the report and also write a debug log: where each failed server stopped, with the call stack.
    [Parameter()]
    [switch]$DebugLog,

    # Also write the report as RTF (Word, LibreOffice, Outlook) next to the Markdown file, and open it.
    # Works with -DryRun, -DebugLog, -Only, -Choose and -MultiClientMode.
    [Parameter()]
    [switch]$OutRTF,

    # A partial report: only the servers whose module or name contains one of these words, e.g. -Only veeam,sql.
    # The modules: iLO, iDRAC, BMC, NAS, StorMagic, VMware, HyperV, Veeam (both Veeam modules), VeeamApi,
    # Commvault (Cloud and on-premises), CommvaultCloud, CommvaultOnPrem, SQL; or a server name or IP address.
    # Tab completes them (the list is the same in Report.ps1).
    [Parameter()]
    [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete)
            'iLO', 'iDRAC', 'BMC', 'NAS', 'StorMagic', 'VMware', 'HyperV', 'Veeam', 'VeeamApi', 'Commvault', 'CommvaultCloud', 'CommvaultOnPrem', 'SQL' |
                Where-Object { $_ -like "$wordToComplete*" }
        })]
    [string[]]$Only,

    # A partial report: pick its servers from the list of configured servers.
    [Parameter()]
    [switch]$Choose,

    # Several clients on this computer, e.g. a technician's laptop: before the report or -Configure,
    # pick a client vault of the SecretStore, or create an empty one.
    [Parameter()]
    [switch]$MultiClientMode,

    # Import or export Keeper entries over its API (Keeper.ps1) after updating, instead of the report.
    # The Keeper scripts are downloaded the first time.
    [Parameter()]
    [switch]$Keeper,

    # Install or update the Claude skills of the repository (skills\, Install-Skills.ps1) in this Windows
    # user's Claude folder after updating, instead of the report. They are downloaded the first time, then
    # kept up to date and installed again by every run that downloads a newer version. Also connects Claude
    # Code to the report site, so Claude reads the reports there (asks for the WordPress sign-in when needed).
    [Parameter()]
    [switch]$Skills,

    # Switch this computer to Microsoft's online updates and install them (Force-Online-WU.ps1) after
    # updating, instead of the report. As administrator.
    [Parameter()]
    [switch]$ForceOnlineWU,

    # Switch this computer to a WSUS server and install its updates (Force-WSUS-Client.ps1) after updating,
    # instead of the report. As administrator.
    [Parameter()]
    [switch]$ForceWSUSWU,

    # With -ForceWSUSWU: the WSUS server, without http://. Asked when not given.
    [Parameter()]
    [string]$WsusServer,

    # With -ForceOnlineWU or -ForceWSUSWU: $false keeps the Windows Update cache instead of resetting it.
    [Parameter()]
    [bool]$DeepReset = $true,

    # With -ForceOnlineWU or -ForceWSUSWU: the version of Windows to go to, e.g. 'Windows 11 25H2', or keep.
    # Asked when not given, with the newest version the computer can take proposed.
    # With -UpdateVeeam: latest (the default), newest (a new major version included) or a build, e.g. 13.2.0.193.
    [Parameter()]
    [string]$TargetVersion,

    # With -ForceOnlineWU or -ForceWSUSWU: restart the computer when the updates need it, in 60 seconds, without asking.
    [Parameter()]
    [switch]$ForceReboot,

    # With -ForceOnlineWU or -ForceWSUSWU: never restart the computer. Without either, the script asks at the end.
    [Parameter()]
    [switch]$NoReboot,

    # List the Windows Update backups those two leave, and delete them after a confirmation
    # (Clean-WU-Backup.ps1), after updating, instead of the report. As administrator.
    [Parameter()]
    [switch]$CleanWUBackup,

    # Repair Windows: DISM checks and repairs the component store, then SFC the system files (Repair-Windows.ps1),
    # after updating, instead of the report. As administrator.
    [Parameter()]
    [switch]$RepairWindows,

    # Clean the component store (WinSxS) with DISM /StartComponentCleanup /ResetBase after a confirmation
    # (Clean-WinSxS.ps1), after updating, instead of the report. As administrator.
    [Parameter()]
    [switch]$CleanWinSxS,

    # With -ForceOnlineWU, -ForceWSUSWU, -CleanWUBackup, -RepairWindows, -CleanWinSxS, -InstallWinget, -UpdateVeeam,
    # -VeeamAvExclusions, -CommvaultAvExclusions, -UpdateApps or -WindowsActivation: the tool asks nothing, it checks and fixes what it can (each tool says how; README,
    # "Silent runs").
    [Parameter()]
    [switch]$Silent,

    # Install winget (the Windows Package Manager), or update it to its latest version from GitHub
    # (Install-Winget.ps1), after updating, instead of the report. As administrator, for every user of the
    # computer; otherwise for this Windows user only.
    [Parameter()]
    [switch]$InstallWinget,

    # On a Veeam backup server: install the newest Veeam Backup & Replication patch or release of its major
    # version, downloaded from Veeam and checked (Update-Veeam.ps1), after updating, instead of the report.
    # As administrator.
    [Parameter()]
    [switch]$UpdateVeeam,

    # With -UpdateVeeam: disable the enabled Veeam jobs right before the installation (the running ones end, or are
    # stopped), and enable the same ones again after it (Update-Veeam.ps1 -DisableJobs).
    [Parameter()]
    [switch]$DisableJobs,

    # On a Veeam server: check the antivirus exclusions Veeam needs (KB1999) and add the missing ones to
    # Microsoft Defender after a confirmation (Set-VeeamAvExclusions.ps1), after updating, instead of the report.
    # As administrator.
    [Parameter()]
    [switch]$VeeamAvExclusions,

    # On a Commvault server (CommServe, MediaAgent, client): check the antivirus exclusions Commvault lists and add
    # the missing ones to Microsoft Defender after a confirmation (Set-CommvaultAvExclusions.ps1), after updating,
    # instead of the report. As administrator.
    [Parameter()]
    [switch]$CommvaultAvExclusions,

    # Update the applications of this computer with winget, all of them or those picked (Update-WingetApps.ps1),
    # after updating, instead of the report. As administrator for the applications installed for every user.
    [Parameter()]
    [switch]$UpdateApps,

    # Windows activation and licences: what this computer has, why it is not activated, and its activation after a
    # confirmation (Repair-WindowsActivation.ps1), after updating, instead of the report. As administrator to change it.
    [Parameter()]
    [switch]$WindowsActivation,

    # Run the IT audit of a client (Audit.ps1) after updating, instead of the report. The audit scripts
    # are downloaded the first time. The audit opens in a window by default; -Console runs it in the terminal.
    [Parameter()]
    [switch]$Audit,

    # Run the audit in the terminal instead of its window (the window is the default with -Audit).
    [Parameter()]
    [switch]$Console,

    # The audit's own options, passed on to Audit.ps1 with -Audit (Audit.ps1 says what each one does),
    # e.g. .\Start.ps1 -Audit -AddSubnet 10.0.20.0/24 -Skip SpeedTest.
    [Parameter()]
    [string]$Client,

    [Parameter()]
    [string[]]$Domain,

    [Parameter()]
    [string[]]$Subnet,

    [Parameter()]
    [string[]]$AddSubnet,

    [Parameter()]
    [string[]]$SnmpCommunity,

    [Parameter()]
    [string[]]$Skip,

    [Parameter()]
    [string]$ADServer,

    [Parameter()]
    [pscredential]$ADCredential,

    [Parameter()]
    [pscredential]$AdminCredential,

    [Parameter()]
    [string]$Tenant,

    [Parameter()]
    [switch]$NonInteractive,

    [Parameter()]
    [switch]$ScanOtherNetworks,

    [Parameter()]
    [switch]$Microsoft365,

    # Set internally when the script restarts after all updates were downloaded.
    [Parameter(DontShow)]
    [switch]$UpdatesApplied,

    # Set by older versions, which restart before downloading the other files.
    [Parameter(DontShow)]
    [switch]$SelfUpdated,

    # Set by Configure.ps1 to download the modules just added, without the welcome text.
    [Parameter(DontShow)]
    [switch]$Quiet,

    # Set by the one-liner: the parameters it was given, in a file deleted at once.
    [Parameter(DontShow)]
    [string]$ParameterFile
)

# Started by the one-liner: run again here with the parameters it was given (a switch, a list or a credential stays
# what it is in the file, which a command line would not keep).
if ($ParameterFile) {
    $forwarded = Import-Clixml -LiteralPath $ParameterFile
    Remove-Item -LiteralPath $ParameterFile -Force -ErrorAction SilentlyContinue
    & $PSCommandPath @forwarded
    return
}

# Before the update, so that nothing runs for a mistake.
$updateTools = @('ForceOnlineWU', 'ForceWSUSWU', 'CleanWUBackup', 'RepairWindows', 'CleanWinSxS', 'InstallWinget', 'UpdateVeeam', 'VeeamAvExclusions', 'CommvaultAvExclusions', 'UpdateApps', 'WindowsActivation' | Where-Object { $PSBoundParameters.ContainsKey($_) } | ForEach-Object { "-$_" })
if ($updateTools.Count -gt 1) {
    throw "Only one at a time: $($updateTools -join ', ')."
}
if ($WsusServer -and -not $ForceWSUSWU) {
    throw "-WsusServer goes with -ForceWSUSWU."
}
if ($Silent -and $updateTools.Count -eq 0) {
    throw "-Silent goes with -ForceOnlineWU, -ForceWSUSWU, -CleanWUBackup, -RepairWindows, -CleanWinSxS, -InstallWinget, -UpdateVeeam, -VeeamAvExclusions, -CommvaultAvExclusions, -UpdateApps or -WindowsActivation."
}
foreach ($name in 'ForceReboot', 'NoReboot') {
    if ($PSBoundParameters.ContainsKey($name) -and -not ($ForceOnlineWU -or $ForceWSUSWU)) {
        throw "-$name goes with -ForceOnlineWU or -ForceWSUSWU."
    }
}
if ($DisableJobs -and -not $UpdateVeeam) {
    throw "-DisableJobs goes with -UpdateVeeam."
}
if ($PSBoundParameters.ContainsKey('TargetVersion') -and -not ($ForceOnlineWU -or $ForceWSUSWU -or $UpdateVeeam)) {
    throw "-TargetVersion goes with -ForceOnlineWU, -ForceWSUSWU or -UpdateVeeam."
}
if ($ForceReboot -and $NoReboot) {
    throw "-ForceReboot and -NoReboot don't go together."
}
if ($AutoClean -and $UpdateOnly) {
    throw "-AutoClean and -UpdateOnly don't go together: it would delete the files just downloaded."
}
if ($MultiClientMode -and ($Gui -or $Keeper -or $Skills -or $Audit -or $ForceOnlineWU -or $ForceWSUSWU -or $CleanWUBackup -or $RepairWindows -or $CleanWinSxS -or $InstallWinget -or $UpdateVeeam -or $VeeamAvExclusions -or $CommvaultAvExclusions -or $UpdateApps -or $WindowsActivation -or $UpdateOnly)) {
    $with = @('Gui', 'Keeper', 'Skills', 'Audit', 'ForceOnlineWU', 'ForceWSUSWU', 'CleanWUBackup', 'RepairWindows', 'CleanWinSxS', 'InstallWinget', 'UpdateVeeam', 'VeeamAvExclusions', 'CommvaultAvExclusions', 'UpdateApps', 'WindowsActivation', 'UpdateOnly' | Where-Object { $PSBoundParameters.ContainsKey($_) } | ForEach-Object { "-$_" }) -join ', '
    throw "-MultiClientMode goes with the report (alone, or with -DryRun, -DebugLog, -Only, -Choose or -OutRTF) and with -Configure, not with $with."
}
if ($OutRTF -and ($Gui -or $Keeper -or $Skills -or $Audit -or $ForceOnlineWU -or $ForceWSUSWU -or $CleanWUBackup -or $RepairWindows -or $CleanWinSxS -or $InstallWinget -or $UpdateVeeam -or $VeeamAvExclusions -or $CommvaultAvExclusions -or $UpdateApps -or $WindowsActivation -or $UpdateOnly -or $Configure)) {
    $with = @('Gui', 'Keeper', 'Skills', 'Audit', 'ForceOnlineWU', 'ForceWSUSWU', 'CleanWUBackup', 'RepairWindows', 'CleanWinSxS', 'InstallWinget', 'UpdateVeeam', 'VeeamAvExclusions', 'CommvaultAvExclusions', 'UpdateApps', 'WindowsActivation', 'UpdateOnly', 'Configure' | Where-Object { $PSBoundParameters.ContainsKey($_) } | ForEach-Object { "-$_" }) -join ', '
    throw "-OutRTF goes with the report (alone, or with -DryRun, -DebugLog, -Only, -Choose or -MultiClientMode), not with $with."
}
# -Gui opens a window: the Script Manager, or with -Keeper or -Audit their own. -DebugLog goes with it: Debug log is
# then ticked in the Script Manager, for the reports started there. With another run, one of the two would be left
# out without a word: said instead, before anything is downloaded.
if ($Gui -and -not ($Keeper -or $Audit)) {
    $with = @('Configure', 'DryRun', 'Only', 'Choose', 'Skills', 'ForceOnlineWU', 'ForceWSUSWU', 'CleanWUBackup', 'RepairWindows', 'CleanWinSxS', 'InstallWinget', 'UpdateVeeam', 'VeeamAvExclusions', 'CommvaultAvExclusions', 'UpdateApps', 'WindowsActivation', 'UpdateOnly' | Where-Object { $PSBoundParameters.ContainsKey($_) } | ForEach-Object { "-$_" })
    if ($with.Count -gt 0) {
        throw "-Gui and $($with -join ', ') don't go together: -Gui only opens the Script Manager (Sample report, Configure client and the tools are there), the other runs without it. Give one of them; -AutoClean and -DebugLog (Debug log ticked in the Script Manager) go with -Gui."
    }
}

# GitHub requires TLS 1.2; Windows PowerShell 5.1 may not enable it by default. SystemDefault (0, the
# versions Windows allows, TLS 1.3 included) is kept: adding TLS 1.2 to it would turn the others off,
# also for the reports run in this process.
if ([int][Net.ServicePointManager]::SecurityProtocol -ne 0) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

# The scripts downloaded from GitHub are run, so GitHub always gets the normal certificate check. A
# module run earlier in this PowerShell window may have left its own in place: one accepting any
# certificate (iDRAC, BMC), or one written in PowerShell ({ $true }), which .NET cannot run on its
# own threads, so that every HTTPS call fails with "There is no Runspace available".
[Net.ServicePointManager]::ServerCertificateValidationCallback = $null
$defaultCertPolicy = [Net.ServicePointManager].Assembly.GetType('System.Net.DefaultCertPolicy')
if ($defaultCertPolicy -and [Net.ServicePointManager]::CertificatePolicy -isnot $defaultCertPolicy) {
    [Net.ServicePointManager]::CertificatePolicy = [Activator]::CreateInstance($defaultCertPolicy, $true)
}

# Started from the one-liner (irm ... | iex): there is no file yet, so save Start.ps1
# into $InstallPath and run it from there in a new process, which keeps this session
# clean and works whatever the execution policy is. It then opens the Script Manager.
if (-not $PSCommandPath) {
    New-Item -ItemType Directory -Path $InstallPath -Force | Out-Null
    $startPath = Join-Path $InstallPath "Start.ps1"
    $bootstrapHeaders = @{ "User-Agent" = "PowerShell-Updater" }

    # The repository is private: the one-liner sets GITHUB_TOKEN, which is saved
    # (encrypted for this Windows user on this computer) so later runs can update.
    if ($env:GITHUB_TOKEN) {
        $bootstrapHeaders["Authorization"] = "Bearer $env:GITHUB_TOKEN"
        ConvertTo-SecureString -String $env:GITHUB_TOKEN -AsPlainText -Force |
            Export-Clixml -Path (Join-Path $InstallPath "github-token.xml")
    }

    Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$Owner/$Repository/$Branch/Start.ps1" -OutFile $startPath -UseBasicParsing -Headers $bootstrapHeaders
    Write-Host "Installed to $InstallPath"

    # Without parameters (or with -InstallPath only), it opens the Script Manager. With others, e.g.
    # & ([scriptblock]::Create((irm .../Start.ps1))) -DebugLog -AutoClean, it runs as .\Start.ps1 would with them.
    # They reach the new process in a file it deletes at once (-ParameterFile), so a switch, a list or a credential
    # stays what it is. Started as a file, not as an encoded command, which security software often refuses.
    $forward = @{ Owner = $Owner; Repository = $Repository; Branch = $Branch }
    foreach ($name in @($PSBoundParameters.Keys | Where-Object { $_ -notin 'Owner', 'Repository', 'Branch', 'InstallPath' })) {
        $value = $PSBoundParameters[$name]
        if ($value -is [switch]) {
            $value = $value.IsPresent
        }
        $forward[$name] = $value
    }
    if ($forward.Count -eq 3) {
        $forward.Gui = $true
    }
    $forwardPath = Join-Path ([System.IO.Path]::GetTempPath()) "MOSE-start-$([guid]::NewGuid().ToString('N')).xml"
    $forward | Export-Clixml -LiteralPath $forwardPath
    try {
        & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $startPath -ParameterFile $forwardPath
    }
    catch {
        # A security product may still refuse a new PowerShell ("Access is denied"): Start.ps1 runs in this one, its
        # execution policy set for this PowerShell only.
        Remove-Item -LiteralPath $forwardPath -Force -ErrorAction SilentlyContinue
        Write-Warning "A new PowerShell could not be started ($("$($_.Exception.Message)".Trim())): Start.ps1 runs in this one."
        Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
        & $startPath @forward
    }
    return
}

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
Set-StrictMode -Version Latest

# The audit's options do nothing without -Audit: say so before updating, rather than run the report.
$auditOptions = @('Client', 'Domain', 'Subnet', 'AddSubnet', 'SnmpCommunity', 'Skip', 'ADServer', 'ADCredential', 'AdminCredential', 'Tenant', 'NonInteractive', 'ScanOtherNetworks', 'Microsoft365')
$givenAuditOptions = @($auditOptions | Where-Object { $PSBoundParameters.ContainsKey($_) })
if ($givenAuditOptions.Count -gt 0 -and -not $Audit) {
    throw "$(($givenAuditOptions | ForEach-Object { "-$_" }) -join ', ') $(if ($givenAuditOptions.Count -eq 1) { 'is an option' } else { 'are options' }) of the IT audit: add -Audit."
}

# The version is the git commit this folder was last updated to (kept out of the repository, see .gitignore).
$VersionPath = Join-Path $PSScriptRoot "installed-version.txt"
$InstalledCommit = ""
if (Test-Path $VersionPath) {
    $InstalledCommit = (Get-Content -Path $VersionPath -Raw).Trim()
}

$versionLabel = "unknown"
if ($InstalledCommit) {
    $versionLabel = $InstalledCommit.Substring(0, 7)
}

# A folder without the config has never been installed (e.g. Start.ps1 copied there by hand),
# so everything is downloaded first, even with -SkipUpdate.
$ConfigPath = Join-Path $PSScriptRoot "updater.config.json"
$FirstRun = -not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)
$ModuleListPath = Join-Path $PSScriptRoot "modules.local.json"

# A git clone (the developer's folder): git updates its files, and they may hold changes not yet on
# GitHub, so only the missing ones are downloaded (e.g. a module just added to the configuration).
$GitClone = Test-Path -LiteralPath (Join-Path $PSScriptRoot ".git")

# The tools are only downloaded where they are used (ToolFiles in the config): the one this run starts, by its
# switch or -Tool, comes with the files it needs; those already here are kept up to date.
$ToolSwitches = [ordered]@{
    ForceOnlineWU = 'Force-Online-WU.ps1'; ForceWSUSWU = 'Force-WSUS-Client.ps1'; CleanWUBackup = 'Clean-WU-Backup.ps1'
    RepairWindows = 'Repair-Windows.ps1'; CleanWinSxS = 'Clean-WinSxS.ps1'; InstallWinget = 'Install-Winget.ps1'
    UpdateVeeam = 'Update-Veeam.ps1'; VeeamAvExclusions = 'Set-VeeamAvExclusions.ps1'; CommvaultAvExclusions = 'Set-CommvaultAvExclusions.ps1'; UpdateApps = 'Update-WingetApps.ps1'; WindowsActivation = 'Repair-WindowsActivation.ps1'
}
$WantedTools = @(@($ToolSwitches.Keys | Where-Object { $PSBoundParameters.ContainsKey($_) } | ForEach-Object { $ToolSwitches[$_] }) +
    @($Tool | Where-Object { $_ } | ForEach-Object { "$_".Trim() }) | Select-Object -Unique)
# A tool wanted that is not here is downloaded, even with -SkipUpdate.
$ToolMissing = @($WantedTools | Where-Object { -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $_) -PathType Leaf) }).Count -gt 0

# onIT logo as pixels: T = teal, W = white, N = navy, . = background.
# Each console line shows two pixel rows using half-block characters.
$LogoPixels = @(
    '.......TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTT.......',
    '.....TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTWWWWTTTT.....',
    '...TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTWWWWWWWWTTTT...',
    '..TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTWWWWWWWWWWWWTTT..',
    '..TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTWWWWWWWWWWWWWWTT..',
    '.TTTTTTTTTTTTWWWWWTTTTTWWWTWWWWWTTTTTTTTTTWWWWWWWWWWWWWWTTT.',
    '.TTTTTTTTTTWWWWWWWWWTTTWWWWWWWWWWTTTTTTTTWWNNNWNNNNNNNNNWTT.',
    'TTTTTTTTTTWWWWTTTWWWWTTWWWWWTTWWWWTTTTTTTWWNNNWNNNNNNNNNWTTT',
    'TTTTTTTTTTWWWTTTTTWWWTTWWWTTTTTWWWTTTTTTWWWNNNWWWWNNNWWWWWTT',
    'TTTTTTTTTTWWWTTTTTWWWTTWWWTTTTTWWWTTTTTTWWWNNNWWWWNNNWWWWWTT',
    'TTTTTTTTTTWWWTTTTTWWWTTWWWTTTTTWWWTTTTTTWWWNNNWWWWNNNWWWWWTT',
    'TTTTTTTTTTWWWTTTTTWWWTTWWWTTTTTWWWTTTTTTWWWNNNWWWWNNNWWWWWTT',
    'TTTTTTTTTTWWWWTTTWWWWTTWWWTTTTTWWWTTTTTTTWWNNNWWWWNNNWWWWTTT',
    '.TTTTTTTTTTWWWWWWWWWTTTWWWTTTTTWWWTTTTTTTWWNNNWWWWNNNWWWWTT.',
    '.TTTTTTTTTTTTWWWWWTTTTTWWWTTTTTWWWTTTTTTTTWWWWWWWWWWWWWWTTT.',
    '..TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTWWWWWWWWWWWWWWTT..',
    '..TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTWWWWWWWWWWWWTTT..',
    '...TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTWWWWWWWWTTTT...',
    '.....TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTWWWWTTTT.....',
    '.......TTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTTT.......'
)

# Brand colours as "R;G;B" for 24-bit console colour codes. T is the On IT brand cyan #00BEBE,
# the same teal as the report headers.
$LogoColors = @{ T = "0;190;190"; W = "255;255;255"; N = "26;43;73" }

# The nearest of the 16 console colours, for consoles without 24-bit colour (e.g. PowerShell ISE).
$LogoConsoleColors = @{ T = "DarkCyan"; W = "White"; N = "DarkBlue" }

# Plain-text logo for output written to a file or a pipe.
$AsciiLogo = @(
    '    __________________________________________ ',
    '   /                         _____________    \',
    '  |      ___  _ __          /  ___ _____  \    |',
    '  |     / _ \| ''_ \        |  |_ _|_   _|  |   |',
    '  |    | (_) | | | |       |   | |  | |    |   |',
    '  |     \___/|_| |_|       |  |___| |_|    |   |',
    '   \                        \_____________/   / ',
    '    \________________________________________/  '
)

function Write-Logo {
    $console = -not [Console]::IsOutputRedirected

    if ($console -and $Host.UI.PSObject.Properties["SupportsVirtualTerminal"] -and $Host.UI.SupportsVirtualTerminal) {
        Write-PixelLogo
    }
    elseif ($console -or $Host.Name -eq "Windows PowerShell ISE Host") {
        # PowerShell ISE has no console, so it looks redirected.
        Write-PixelLogo -ConsoleColors
    }
    else {
        Write-AsciiLogo
    }
}

function Write-PixelLogo {
    param([switch]$ConsoleColors)

    # Characters are built at run time so this file stays plain ASCII for Windows PowerShell 5.1.
    $esc = [char]27
    $upperHalf = [string][char]0x2580
    $lowerHalf = [string][char]0x2584

    for ($y = 0; $y -lt $LogoPixels.Count; $y += 2) {
        $top = $LogoPixels[$y]
        $bottom = $LogoPixels[$y + 1]

        # Characters next to each other with the same colours are written together;
        # no colour leaves the console's own background.
        $segments = New-Object System.Collections.ArrayList
        for ($x = 0; $x -lt $top.Length; $x++) {
            $upper = [string]$top[$x]
            $lower = [string]$bottom[$x]

            if ($upper -eq "." -and $lower -eq ".") {
                $char = " "; $foreground = $null; $background = $null
            }
            elseif ($lower -eq ".") {
                $char = $upperHalf; $foreground = $upper; $background = $null
            }
            elseif ($upper -eq ".") {
                $char = $lowerHalf; $foreground = $lower; $background = $null
            }
            else {
                $char = $upperHalf; $foreground = $upper; $background = $lower
            }

            $last = $null
            if ($segments.Count -gt 0) {
                $last = $segments[$segments.Count - 1]
            }
            if ($last -and $last.Foreground -eq $foreground -and $last.Background -eq $background) {
                $last.Text += $char
            }
            else {
                [void]$segments.Add(@{ Text = $char; Foreground = $foreground; Background = $background })
            }
        }

        if ($ConsoleColors) {
            Write-Host "  " -NoNewline
            foreach ($segment in $segments) {
                $colors = @{}
                if ($segment.Foreground) { $colors["ForegroundColor"] = $LogoConsoleColors[$segment.Foreground] }
                if ($segment.Background) { $colors["BackgroundColor"] = $LogoConsoleColors[$segment.Background] }
                Write-Host $segment.Text -NoNewline @colors
            }
            Write-Host ""
        }
        else {
            $line = New-Object System.Text.StringBuilder
            [void]$line.Append("  ")
            foreach ($segment in $segments) {
                $code = "0"
                if ($segment.Foreground) { $code += ";38;2;$($LogoColors[$segment.Foreground])" }
                if ($segment.Background) { $code += ";48;2;$($LogoColors[$segment.Background])" }
                [void]$line.Append("$esc[$($code)m$($segment.Text)")
            }
            [void]$line.Append("$esc[0m")
            Write-Host $line.ToString()
        }
    }
}

function Write-AsciiLogo {
    for ($row = 0; $row -lt $AsciiLogo.Count; $row++) {
        $line = $AsciiLogo[$row].PadRight(48)

        if ($row -eq 0 -or $row -eq $AsciiLogo.Count - 1) {
            Write-Host $line -ForegroundColor DarkCyan
            continue
        }

        # Columns: pill | "on" | pill | circle | "IT" (circle edge on its first and last row) | circle | pill
        $itColor = "Blue"
        if ($row -eq 1 -or $row -eq $AsciiLogo.Count - 2) {
            $itColor = "White"
        }

        $parts = @(
            @(0, 7, "DarkCyan"), @(7, 13, "White"), @(20, 7, "DarkCyan"),
            @(27, 3, "White"), @(30, 11, $itColor), @(41, 3, "White"), @(44, 4, "DarkCyan")
        )
        foreach ($part in $parts) {
            Write-Host $line.Substring($part[0], $part[1]) -ForegroundColor $part[2] -NoNewline
        }
        Write-Host ""
    }
}

# Shown once per run; the restart after a self-update confirms it instead.
if ($UpdatesApplied -or $SelfUpdated) {
    Write-Host "Restarted with the new Start.ps1." -ForegroundColor Green
    Write-Host ""
}
elseif (-not $Quiet) {
    Write-Host ""
    # Skipped for -UpdateOnly, whose output the Script Manager shows as plain text.
    if (-not $UpdateOnly) {
        Write-Logo
        Write-Host ""
    }
    Write-Host "Welcome to MOSE (version $versionLabel), $env:USERNAME!" -ForegroundColor Cyan
    Write-Host "This keeps the MOSE report scripts up to date from GitHub and runs the report of the client configured on this computer."
    Write-Host ""
    Write-Host "  .\Start.ps1 -Configure   Enter or change the client, its servers and credentials" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -DryRun      Preview the report with sample data, without contacting any server" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -DebugLog    Run the report and log where each failed server stopped" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Only veeam,sql  Run only the servers whose module or name contains these words:" -ForegroundColor DarkGray
    Write-Host "                           iLO, iDRAC, BMC, NAS, StorMagic, VMware, HyperV, Veeam, VeeamApi," -ForegroundColor DarkGray
    Write-Host "                           Commvault, CommvaultCloud, CommvaultOnPrem, SQL, or a server name (Tab completes)" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Choose      Pick the servers of the report from a list" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -OutRTF      Also write the report as RTF, for Word (with the options above too)" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -MultiClientMode  Several clients here: pick a client vault (or create an empty one)," -ForegroundColor DarkGray
    Write-Host "                           then its report; with -Configure, its configuration" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Keeper      Import or export Keeper entries over its API" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Keeper -Gui The same in a window" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Skills      Install or update the Claude skills (health-check summary) and connect" -ForegroundColor DarkGray
    Write-Host "                           Claude Code to the report site (asks for the WordPress sign-in when needed)" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -ForceOnlineWU  As administrator: switch this computer to Microsoft's updates and install them" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -ForceWSUSWU -WsusServer wsus01  As administrator: the same from a WSUS server" -ForegroundColor DarkGray
    Write-Host "                           With -TargetVersion 'Windows 11 25H2', -ForceReboot or -NoReboot, nothing is asked" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -CleanWUBackup  As administrator: delete the Windows Update backups those two leave" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -RepairWindows  As administrator: repair Windows (DISM, then SFC)" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -CleanWinSxS  As administrator: clean the component store (DISM /ResetBase), after a confirmation" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -InstallWinget  Install winget or update it to its latest version (as administrator: for every user)" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -UpdateVeeam  As administrator, on a Veeam server: install Veeam's newest patch or release of its" -ForegroundColor DarkGray
    Write-Host "                           version (-TargetVersion newest: a new major version too), downloaded and checked" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -VeeamAvExclusions  As administrator, on a Veeam server: check the antivirus exclusions Veeam" -ForegroundColor DarkGray
    Write-Host "                           needs (KB1999) and add the missing ones to Microsoft Defender, after a confirmation" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -CommvaultAvExclusions  As administrator, on a Commvault server: the same for the exclusions" -ForegroundColor DarkGray
    Write-Host "                           Commvault lists (CommServe, MediaAgent, client)" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -UpdateApps  Update the applications with winget: all of them, or those picked from the list" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -WindowsActivation  Windows activation and licences: why it is not activated, then its activation" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -RepairWindows -Silent  Any of these tools without a question: it checks, then fixes what it can" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Audit     Audit a client's network, AD, servers, Microsoft 365 and domains (opens the audit window)" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Audit -Console  The same in the terminal instead of the window" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Audit -AddSubnet 10.0.20.0/24  The audit's options (see Audit.ps1) work here too" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Gui         Open the Script Manager to turn reports on/off and run them" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -AutoClean   With any of these: when it ends (or at the next start of Windows after a crash)," -ForegroundColor DarkGray
    Write-Host "                           delete every script, Start.ps1 too, keeping the reports and the logs (the" -ForegroundColor DarkGray
    Write-Host "                           configuration stays in the vault)" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Tool Update-Veeam.ps1 -UpdateOnly  Download a tool now: each one is downloaded the first time" -ForegroundColor DarkGray
    Write-Host "                           it is used (its switch, or the Script Manager)" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -UpdateOnly  Update without running anything" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -SkipUpdate  Run without checking GitHub" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -Version v1.0.0-rc.1  Update to a tag (or a branch or commit) instead of the latest" -ForegroundColor DarkGray
    Write-Host "  .\Start.ps1 -SaveToken   Replace the saved GitHub token" -ForegroundColor DarkGray
    Write-Host ""
    if ($FirstRun) {
        Write-Host "First run in this folder: downloading every script from GitHub..." -ForegroundColor DarkGray
    }
    elseif ($SkipUpdate) {
        Write-Host "Update check skipped." -ForegroundColor DarkGray
    }
    else {
        Write-Host "Checking GitHub for updates..." -ForegroundColor DarkGray
    }
    Write-Host ""
}

$ApiBase = "https://api.github.com/repos/$Owner/$Repository"
$Headers = @{ "User-Agent" = "PowerShell-Updater" }

# A private repository needs a GitHub token with read access to it: GITHUB_TOKEN, or the one
# saved by the one-liner, -GitHubToken or -SaveToken (kept out of the repository, see .gitignore).
# A public one needs none, so a first run only asks for it when GitHub refuses the files without it.
$TokenPath = Join-Path $PSScriptRoot "github-token.xml"
if ($GitHubToken) {
    ConvertTo-SecureString -String $GitHubToken -AsPlainText -Force |
        Export-Clixml -Path $TokenPath
    Write-Host "Saved the GitHub token to $TokenPath" -ForegroundColor Green
    # Not passed again when the script restarts after updating itself.
    [void]$PSBoundParameters.Remove("GitHubToken")
}
elseif (-not $SaveToken -and $FirstRun -and -not $env:GITHUB_TOKEN -and -not (Test-Path $TokenPath)) {
    try {
        Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$Owner/$Repository/$Branch/updater.config.json" -Method Head -UseBasicParsing -Headers $Headers | Out-Null
    }
    catch {
        Write-Host "GitHub doesn't give the files without a token, so $Owner/$Repository is private. The token needs read access to it (see README.md)." -ForegroundColor Yellow
        $SaveToken = $true
    }
}
if ($SaveToken) {
    Read-Host -Prompt "GitHub token with read access to $Owner/$Repository" -AsSecureString |
        Export-Clixml -Path $TokenPath
    Write-Host "Saved the GitHub token to $TokenPath" -ForegroundColor Green
    # Not asked again when the script restarts after updating itself.
    [void]$PSBoundParameters.Remove("SaveToken")
}

$token = $env:GITHUB_TOKEN
if (-not $token -and (Test-Path $TokenPath)) {
    $token = [System.Net.NetworkCredential]::new("", (Import-Clixml -Path $TokenPath)).Password
}
if ($token) {
    $Headers["Authorization"] = "Bearer $token"
}

# A download error with its cause, e.g. "The underlying connection was closed: ... (An existing
# connection was forcibly closed by the remote host)", which tells a blocked network from a TLS problem.
function Get-WebErrorText {
    param(
        [System.Exception]$Exception
    )

    # Without its final period, which the messages around it add.
    $text = $Exception.Message.Trim().TrimEnd('.')
    $inner = $Exception
    while ($inner.InnerException) {
        $inner = $inner.InnerException
    }
    if ($inner -ne $Exception -and -not $text.Contains($inner.Message.Trim().TrimEnd('.'))) {
        $text += " ($($inner.Message.Trim().TrimEnd('.')))"
    }
    return $text
}

# The HTTP status GitHub answered with, or $null when it did not answer at all.
function Get-WebStatusCode {
    param(
        [System.Exception]$Exception
    )

    if ($Exception -is [System.Net.WebException] -and $Exception.Response) {
        return [int]$Exception.Response.StatusCode
    }
    return $null
}

# Git's hash of a local file, the same value GitHub lists for each file in the repository.
function Get-GitBlobHash {
    param(
        [string]$Path
    )

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $header = [System.Text.Encoding]::ASCII.GetBytes("blob $($bytes.Length)`0")
    $sha1 = [System.Security.Cryptography.SHA1]::Create()

    try {
        $sha1.TransformBlock($header, 0, $header.Length, $null, 0) | Out-Null
        $sha1.TransformFinalBlock($bytes, 0, $bytes.Length) | Out-Null
        return -join ($sha1.Hash | ForEach-Object { $_.ToString("x2") })
    }
    finally {
        $sha1.Dispose()
    }
}

# Downloads one file only when it is missing or differs from the repository;
# returns $true when the local copy changed.
function Update-RepoFile {
    param(
        [string]$Name
    )

    $repoPath = $Name -replace '\\', '/'
    $destination = Join-Path $PSScriptRoot $Name
    if ($GitClone -and (Test-Path -LiteralPath $destination)) {
        return $false
    }

    # With the API's file hashes, skip unchanged files without downloading them.
    if ($RemoteHashes) {
        if (-not $RemoteHashes.ContainsKey($repoPath)) {
            Write-Warning "$Name is not in the repository."
            return $false
        }

        if ((Test-Path $destination) -and (Get-GitBlobHash $destination) -eq $RemoteHashes[$repoPath]) {
            return $false
        }
    }

    $tempFile = [System.IO.Path]::GetTempFileName()

    try {
        # Download from the exact commit when known, so a just-pushed change is never served stale.
        Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$Owner/$Repository/$DownloadRef/$repoPath" -OutFile $tempFile -UseBasicParsing -Headers $Headers

        # Without the API's hashes, compare the download with the local file instead.
        if (-not $RemoteHashes -and (Test-Path $destination) -and
            (Get-FileHash $tempFile).Hash -eq (Get-FileHash $destination).Hash) {
            return $false
        }

        $destinationFolder = Split-Path -Parent $destination
        if (-not (Test-Path $destinationFolder)) {
            New-Item -ItemType Directory -Path $destinationFolder -Force | Out-Null
        }

        Copy-Item -Path $tempFile -Destination $destination -Force
        Write-Host "Updated: $Name"
        return $true
    }
    finally {
        Remove-Item -Path $tempFile -Force -ErrorAction SilentlyContinue
    }
}

# -AutoClean: what MOSE downloaded or made in a folder to work goes, Start.ps1 too, and the results stay (the
# reports, the debug logs, the audits, the exports). Only names MOSE uses are deleted, so a file someone else put in
# the folder is never touched; the folder itself goes when nothing is left in it. The client's configuration and
# passwords are in the vault, not there, and stay. Self-contained: the clean-up planned at the next start of Windows
# runs it from a script of its own (Register-AutoCleanAtBoot), Start.ps1 being gone by then.
function Invoke-MoseAutoClean {
    param(
        [string]$Folder,
        # The name Start.ps1 was run as (it may be start.ps1).
        [string]$StartName = 'Start.ps1',
        # The temporary folder of the Windows user who ran it (the clean-up at startup runs as the system).
        [string]$TempFolder = [System.IO.Path]::GetTempPath()
    )

    if (Test-Path -LiteralPath (Join-Path $Folder '.git')) {
        Write-Warning "-AutoClean: $Folder is a git clone, so nothing is deleted."
        return
    }

    # Every script of the configuration (a tool listed with options, "Update-Veeam.ps1 -Diagnose", by its file),
    # the configuration, the settings of this computer, the GitHub token, the caches, and Start.ps1.
    $configPath = Join-Path $Folder 'updater.config.json'
    $names = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $cleanConfig = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
            foreach ($group in 'Files', 'Modules', 'Keeper', 'Skills', 'Audit', 'Scripts', 'Tools') {
                if ($cleanConfig.PSObject.Properties[$group]) {
                    foreach ($entry in @($cleanConfig.$group)) {
                        $names.Add(("$entry" -replace '^(.+?\.ps1)\s+.*$', '$1'))
                    }
                }
            }
            # The tools, downloaded where they were used, and the files they need.
            if ($cleanConfig.PSObject.Properties['ToolFiles']) {
                foreach ($entry in $cleanConfig.ToolFiles.PSObject.Properties) {
                    $names.Add($entry.Name)
                    foreach ($need in @($entry.Value | Where-Object { $_ })) { $names.Add("$need") }
                }
            }
        }
        catch {
            Write-Warning "-AutoClean: $configPath can't be read, so only the settings are deleted: $($_.Exception.Message)"
        }
    }
    foreach ($name in 'updater.config.json', 'scripts.local.json', 'modules.local.json', 'installed-version.txt', 'github-token.xml', 'keeper.local.json', 'Renew-CommvaultToken.log', 'MOSE.ico', 'Start.ps1', $StartName) {
        $names.Add($name)
    }

    $files = @($names | Where-Object { $_ } | Select-Object -Unique | ForEach-Object { Join-Path $Folder $_ })
    # The vault password of Renew-CommvaultToken.ps1, and the Subscriptions exports kept for the next reports.
    $files += @(Get-ChildItem -LiteralPath $Folder -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*.password.xml' -or $_.Name -like 'Subscriptions_*.csv' } | ForEach-Object { $_.FullName })
    # What the scripts leave in the temporary folder when a run stops halfway, and the download of Update-Veeam.ps1
    # (its logs stay).
    $files += @(Get-ChildItem -LiteralPath $TempFolder -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'MOSE-*' -or $_.Name -like 'mose-audit-dev-*' -or $_.Name -like 'VeeamReport_*.md*' -or $_.Name -like 'VeeamReportCredential_*.xml' } |
        ForEach-Object { $_.FullName })
    $veeamFolder = Join-Path $env:ProgramData 'MOSE\Update-Veeam'
    $files += @(Get-ChildItem -LiteralPath $veeamFolder -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.iso', '.exe', '.msi', '.part' -or $_.Name -like 'answer_*.xml' } | ForEach-Object { $_.FullName })
    # The desktop shortcut the Script Manager made to this folder (Settings): it would open nothing once the folder is
    # gone. On this Windows user's desktop and every user's.
    foreach ($desktop in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory')) | Where-Object { $_ }) {
        $link = Join-Path $desktop 'MOSE Script Manager.lnk'
        if (-not (Test-Path -LiteralPath $link -PathType Leaf)) {
            continue
        }
        try {
            $arguments = "$((New-Object -ComObject WScript.Shell).CreateShortcut($link).Arguments)"
            if ($arguments.IndexOf((Join-Path $Folder 'Start.ps1'), [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $files += $link
            }
        }
        catch { }
    }
    $folders = @((Join-Path $Folder 'audit-cache'), (Join-Path $Folder 'skills-upload')) +
        @(Get-ChildItem -LiteralPath $TempFolder -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like 'gh-update-*' -or $_.Name -like 'CommvaultReport_*' -or $_.Name -like 'MOSE-winget-*' } |
            ForEach-Object { $_.FullName })

    $deleted = 0
    $failed = @()
    foreach ($file in $files) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
            continue
        }
        try {
            Remove-Item -LiteralPath $file -Force -ErrorAction Stop
            $deleted++
        }
        catch {
            $failed += $file
        }
    }
    foreach ($item in $folders) {
        if (-not (Test-Path -LiteralPath $item -PathType Container)) {
            continue
        }
        try {
            Remove-Item -LiteralPath $item -Recurse -Force -ErrorAction Stop
            $deleted++
        }
        catch {
            $failed += $item
        }
    }

    # The folders the skills' files were in (skills\health-check-summary\assets...), once empty, deepest first.
    $subfolders = @($names | Where-Object { $_ -match '[\\/]' } | ForEach-Object {
            $sub = Split-Path -Parent ($_ -replace '/', '\')
            while ($sub) {
                $sub
                $sub = Split-Path -Parent $sub
            }
        } | Select-Object -Unique | Sort-Object -Property Length -Descending)
    foreach ($sub in $subfolders) {
        $path = Join-Path $Folder $sub
        if ((Test-Path -LiteralPath $path -PathType Container) -and -not (Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        }
    }

    Write-Host "-AutoClean: deleted $deleted file(s) and folder(s) MOSE downloaded or made to work, Start.ps1 included." -ForegroundColor Green
    foreach ($item in $failed) {
        Write-Warning "-AutoClean: could not delete $item (in use?)."
    }
    $left = @(Get-ChildItem -LiteralPath $Folder -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    if ($left.Count -gt 0) {
        Write-Host "Left in ${Folder}: $($left -join ', ')" -ForegroundColor DarkGray
    }
    else {
        # Nothing left: the folder goes too (not while a PowerShell window is in it).
        Remove-Item -LiteralPath $Folder -Force -ErrorAction SilentlyContinue
        Write-Host "Nothing left in $Folder$(if (Test-Path -LiteralPath $Folder) { '' } else { ': removed' })." -ForegroundColor DarkGray
    }
}

# The clean-up of this folder planned at the next start of Windows: its name, its script (outside the folder, which
# it cleans) and whether it is a scheduled task (as administrator) or a RunOnce entry of this Windows user.
function Get-AutoCleanAtBoot {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hash = -join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes("$PSScriptRoot".ToLowerInvariant())) | Select-Object -First 4 | ForEach-Object { $_.ToString('x2') }) }
    finally { $sha.Dispose() }
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $scripts = @((Join-Path $env:ProgramData "MOSE\AutoClean\AutoClean_$hash.ps1"), (Join-Path $env:LOCALAPPDATA "MOSE\AutoClean\AutoClean_$hash.ps1"))
    return [pscustomobject]@{ Name = "MOSE AutoClean $hash"; Admin = $isAdmin; Script = $(if ($isAdmin) { $scripts[0] } else { $scripts[1] }); Scripts = $scripts }
}

# -AutoClean, as the run starts: the clean-up is also planned at the next start of Windows, for a run that ends
# without it (a crash, its window closed, a restart): a scheduled task at startup as administrator (run as the
# system), else a RunOnce entry at this user's next sign-in. Its script cleans with Invoke-MoseAutoClean, then
# deletes itself and the task. A run that ends normally cancels it.
function Register-AutoCleanAtBoot {
    $plan = Get-AutoCleanAtBoot
    $quote = { param($Text) "'" + ("$Text" -replace "'", "''") + "'" }
    try {
        New-Item -ItemType Directory -Path (Split-Path -Parent $plan.Script) -Force | Out-Null
        $lines = @(
            "# Written by Start.ps1 -AutoClean on $(Get-Date -Format 'yyyy-MM-dd HH:mm'): cleans $PSScriptRoot at the next start of Windows,"
            '# for a run that ended without it, then deletes itself.'
            'function Invoke-MoseAutoClean {'
            "$(${function:Invoke-MoseAutoClean})".Trim()
            '}'
            "Invoke-MoseAutoClean -Folder $(& $quote $PSScriptRoot) -StartName $(& $quote (Split-Path -Leaf $PSCommandPath)) -TempFolder $(& $quote ([System.IO.Path]::GetTempPath()))"
            "try { Unregister-ScheduledTask -TaskName $(& $quote $plan.Name) -Confirm:`$false -ErrorAction Stop } catch { }"
            'Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue'
        )
        # With a byte order mark: Windows PowerShell reads a path with accents right.
        [System.IO.File]::WriteAllText($plan.Script, ($lines -join "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
        $powershell = Join-Path $PSHOME 'powershell.exe'
        $arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$($plan.Script)`""
        if ($plan.Admin) {
            $action = New-ScheduledTaskAction -Execute $powershell -Argument $arguments
            $trigger = New-ScheduledTaskTrigger -AtStartup
            $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
            Register-ScheduledTask -TaskName $plan.Name -Action $action -Trigger $trigger -Principal $principal -Description "Cleans $PSScriptRoot (Start.ps1 -AutoClean) when a run ended without it." -Force -ErrorAction Stop | Out-Null
            Write-Host "-AutoClean: also planned at the next start of Windows (task `"$($plan.Name)`"), in case this run ends without it." -ForegroundColor DarkGray
        }
        else {
            Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name $plan.Name -Value "`"$powershell`" $arguments" -ErrorAction Stop
            Write-Host "-AutoClean: also planned at the next sign-in of $env:USERNAME, in case this run ends without it." -ForegroundColor DarkGray
        }
    }
    catch {
        Write-Warning "-AutoClean: the clean-up could not be planned for the next start of Windows ($($_.Exception.Message)): if this run ends without it, run the one-liner with -AutoClean again."
    }
}

# The clean-up planned at the next start of Windows, cancelled: the run ended with its clean-up, or this folder is
# used again without -AutoClean.
function Unregister-AutoCleanAtBoot {
    $plan = Get-AutoCleanAtBoot
    if (-not @($plan.Scripts | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }).Count) {
        return
    }
    try { Unregister-ScheduledTask -TaskName $plan.Name -Confirm:$false -ErrorAction Stop } catch { }
    try { Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name $plan.Name -ErrorAction Stop } catch { }
    foreach ($script in $plan.Scripts) {
        Remove-Item -LiteralPath $script -Force -ErrorAction SilentlyContinue
    }
}

# -AutoClean, when the run ends: the scripts started from the Script Manager (-Gui) end first, then the clean-up,
# and the one planned at the next start of Windows is cancelled.
function Invoke-AutoClean {
    Write-Host ""
    if ($GitClone) {
        Write-Warning "-AutoClean: this folder is a git clone, so nothing is deleted."
        return
    }
    $running = @(Get-CimInstance -ClassName Win32_Process -Filter "ParentProcessId = $PID" -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -in 'powershell.exe', 'pwsh.exe' })
    if ($running.Count -gt 0) {
        Write-Host "-AutoClean: waiting for the $($running.Count) script(s) still running to end..." -ForegroundColor DarkGray
        foreach ($process in $running) {
            Wait-Process -Id $process.ProcessId -ErrorAction SilentlyContinue
        }
    }
    Invoke-MoseAutoClean -Folder $PSScriptRoot -StartName (Split-Path -Leaf $PSCommandPath)
    Unregister-AutoCleanAtBoot
    Remove-Item -Path Env:\MOSE_AUTOCLEAN -ErrorAction SilentlyContinue
}

# -AutoClean: the clean-up is also planned at the next start of Windows, before anything is downloaded, in case this
# run ends without it (a crash, its window closed, a restart). The scripts this run starts (from the Script Manager)
# inherit MOSE_AUTOCLEAN, so that they don't cancel it. A run without it cancels a clean-up still planned for this
# folder: it is used again. Also after the restart of an updated Start.ps1 (-UpdatesApplied): the older one that ran
# first may not have done it, and doing it twice changes nothing.
if ($AutoClean -and -not $GitClone) {
    $env:MOSE_AUTOCLEAN = '1'
    Register-AutoCleanAtBoot
}
elseif (-not $AutoClean -and -not $env:MOSE_AUTOCLEAN) {
    Unregister-AutoCleanAtBoot
}

if (-not $UpdatesApplied -and ($FirstRun -or -not $SkipUpdate -or $ToolMissing)) {
    $restart = $false
    $skillsChanged = @()

    try {
        # Ask GitHub for the latest commit and the hash of every file in it,
        # so only the files that changed are downloaded.
        try {
            $commit = Invoke-RestMethod -Uri "$ApiBase/commits/$Branch" -Headers $Headers
            $tree = Invoke-RestMethod -Uri "$ApiBase/git/trees/$($commit.sha)?recursive=1" -Headers $Headers
            $RemoteHashes = @{}
            $tree.tree | Where-Object { $_.type -eq "blob" } | ForEach-Object { $RemoteHashes[$_.path] = $_.sha }
            $DownloadRef = $commit.sha
        }
        catch {
            # The API allows 60 requests an hour per network without a token; plain file
            # downloads have no such limit, so compare the files directly instead.
            Write-Host "GitHub API unavailable ($(Get-WebErrorText $_.Exception)), comparing files directly." -ForegroundColor DarkGray
            $commit = $null
            $RemoteHashes = $null
            $DownloadRef = $Branch
        }

        # 1. Download every update first: this script, the config, then every file it lists.
        #    Named as in the repository, whose paths are case-sensitive (the file may be saved as start.ps1).
        $restart = -not $SelfUpdated -and (Update-RepoFile -Name "Start.ps1")
        $configChanged = Update-RepoFile -Name "updater.config.json"
        $config = Get-Content -Path $ConfigPath -Raw | ConvertFrom-Json

        # Module scripts only for the client configured on this computer (listed by Configure.ps1
        # and Report.ps1), so a computer only has the modules it uses.
        $usedModules = @()
        if (Test-Path $ModuleListPath) {
            # Inner parentheses: Windows PowerShell returns a JSON array as one object.
            $usedModules = @((Get-Content -Path $ModuleListPath -Raw | ConvertFrom-Json))
        }
        $files = @($config.Files) + @($config.Modules | Where-Object { $usedModules -contains $_ })
        # The Keeper scripts only where Keeper is used: with -Keeper, and once they are here.
        if ($config.PSObject.Properties['Keeper']) {
            $files += @($config.Keeper | Where-Object { $Keeper -or (Test-Path -LiteralPath (Join-Path $PSScriptRoot $_) -PathType Leaf) })
        }
        # The Claude skills only where they are used: with -Skills, and once Install-Skills.ps1 is here,
        # all of them, so a file added to a skill later reaches this computer too.
        if ($config.PSObject.Properties['Skills'] -and
            ($Skills -or (Test-Path -LiteralPath (Join-Path $PSScriptRoot "Install-Skills.ps1") -PathType Leaf))) {
            $files += @($config.Skills)
        }
        # The audit scripts only where audits are run: with -Audit, and once they are here.
        if ($config.PSObject.Properties['Audit']) {
            $files += @($config.Audit | Where-Object { $Audit -or (Test-Path -LiteralPath (Join-Path $PSScriptRoot $_) -PathType Leaf) })
        }
        # The tools only where they are used: the one started now, with the files it needs, and those already here.
        if ($config.PSObject.Properties['ToolFiles']) {
            $known = @($config.ToolFiles.PSObject.Properties | ForEach-Object { $_.Name })
            foreach ($name in @($WantedTools | Where-Object { $known -notcontains $_ -and @($config.Files) -notcontains $_ })) {
                Write-Warning "-Tool $name`: not a tool of updater.config.json (ToolFiles)."
            }
            foreach ($entry in $config.ToolFiles.PSObject.Properties) {
                if ($WantedTools -contains $entry.Name -or (Test-Path -LiteralPath (Join-Path $PSScriptRoot $entry.Name) -PathType Leaf)) {
                    $files += $entry.Name
                    $files += @($entry.Value | Where-Object { $_ })
                }
            }
        }
        $files = @($files | Select-Object -Unique)
        $changed = @($files | Where-Object { Update-RepoFile -Name $_ })
        $skillsChanged = @($changed | Where-Object { $config.PSObject.Properties['Skills'] -and @($config.Skills) -contains $_ })

        if ($GitClone) {
            Write-Host "This folder is a git clone: its files are not replaced by GitHub's (git pull or Sync updates them)$(if ($changed.Count -gt 0) { "; downloaded the missing $($changed -join ', ')" })." -ForegroundColor Yellow
        }
        elseif (-not $restart -and -not $configChanged -and $changed.Count -eq 0) {
            Write-Host "Everything is up to date."
        }

        # The version comes from the API, so it is only known when the API answered.
        if ($commit -and -not $GitClone) {
            $date = ([datetime]$commit.commit.committer.date).ToLocalTime().ToString("yyyy-MM-dd HH:mm")
            $message = ($commit.commit.message -split "`n")[0]
            $versionText = "version $($commit.sha.Substring(0, 7)) ($date): $message"

            if ($commit.sha -ne $InstalledCommit) {
                Set-Content -Path $VersionPath -Value $commit.sha -Encoding ascii
                Write-Host "Updated to $versionText" -ForegroundColor Green
            }
            else {
                Write-Host "Running $versionText" -ForegroundColor DarkGray
            }
        }
        Write-Host ""
    }
    catch {
        # Without the config there is no local version to fall back on.
        if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
            throw "Could not download the scripts from GitHub: $(Get-WebErrorText $_.Exception). Check that this computer can reach GitHub and the GitHub token (replace it with: .\Start.ps1 -SaveToken), then run Start.ps1 again."
        }
        $statusCode = Get-WebStatusCode $_.Exception
        if ($null -eq $statusCode -and $_.Exception -is [System.Net.WebException]) {
            # No answer at all: a network without GitHub access (firewall, proxy), or TLS refused.
            Write-Warning "GitHub can't be reached from this computer, so the local version ($versionLabel) runs: $(Get-WebErrorText $_.Exception). TLS protocols: $([Net.ServicePointManager]::SecurityProtocol). To skip this check: .\Start.ps1 -SkipUpdate"
        }
        else {
            Write-Warning "Update check failed, running the local version: $(Get-WebErrorText $_.Exception)."
            # GitHub answers 404 for a private repository asked without a token.
            if (-not $token -and $statusCode -in 401, 403, 404) {
                Write-Warning "No GitHub token is saved on this computer. Save one with: .\Start.ps1 -SaveToken"
            }
        }
    }

    # A newer version of the Claude skills was downloaded: install it now, so this computer's skills
    # stay the same as GitHub's (Install-Skills.ps1 keeps a copy of the ones it replaces).
    if ($skillsChanged.Count -gt 0 -and -not $Skills) {
        try {
            & (Join-Path $PSScriptRoot "Install-Skills.ps1")
        }
        catch {
            Write-Warning "The Claude skills were downloaded but not installed: $($_.Exception.Message). Install them with: .\Start.ps1 -Skills"
        }
        Write-Host ""
    }

    # 2. If this script changed, restart so the new version runs the scripts.
    #    The other scripts are read from disk when they run, so they need no restart.
    if ($restart) {
        Write-Host "Start.ps1 was updated, restarting with the new version..." -ForegroundColor Green
        & $PSCommandPath @PSBoundParameters -UpdatesApplied
        return
    }
}

# The run itself; -AutoClean then cleans, also when it failed or was stopped (Ctrl+C).
try {
    # A tool this run needs that could not be downloaded (GitHub not reachable): said, rather than "not recognized".
    $stillMissing = @($WantedTools | Where-Object { -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $_) -PathType Leaf) })
    if ($stillMissing.Count -gt 0) {
        $message = "$($stillMissing -join ', ') could not be downloaded (tools are downloaded the first time they are used): run .\Start.ps1 -Tool $($stillMissing -join ',') -UpdateOnly where GitHub can be reached."
        if ($UpdateOnly) { Write-Warning $message } else { throw $message }
    }

    if ($UpdateOnly) {
        return
    }

    if ($Configure) {
        & (Join-Path $PSScriptRoot "Configure.ps1") -MultiClientMode:$MultiClientMode
        return
    }

    if ($Keeper) {
        # -Gui: its window instead of its questions.
        & (Join-Path $PSScriptRoot "Keeper.ps1") -Gui:$Gui
        return
    }

    if ($Skills) {
        & (Join-Path $PSScriptRoot "Install-Skills.ps1") -OpenUpload -ReportSite
        return
    }

    if ($CleanWUBackup) {
        & (Join-Path $PSScriptRoot "Clean-WU-Backup.ps1") -Silent:$Silent
        return
    }

    if ($RepairWindows) {
        & (Join-Path $PSScriptRoot "Repair-Windows.ps1") -Silent:$Silent
        return
    }

    if ($CleanWinSxS) {
        & (Join-Path $PSScriptRoot "Clean-WinSxS.ps1") -Silent:$Silent
        return
    }

    if ($InstallWinget) {
        & (Join-Path $PSScriptRoot "Install-Winget.ps1") -Silent:$Silent
        return
    }

    if ($UpdateVeeam) {
        $veeamParameters = @{ Silent = $Silent }
        if ($DisableJobs) {
            $veeamParameters.DisableJobs = $true
        }
        if ($TargetVersion) {
            $veeamParameters.TargetVersion = $TargetVersion
        }
        & (Join-Path $PSScriptRoot "Update-Veeam.ps1") @veeamParameters
        return
    }

    if ($VeeamAvExclusions) {
        & (Join-Path $PSScriptRoot "Set-VeeamAvExclusions.ps1") -Silent:$Silent
        return
    }

    if ($CommvaultAvExclusions) {
        & (Join-Path $PSScriptRoot "Set-CommvaultAvExclusions.ps1") -Silent:$Silent
        return
    }

    if ($UpdateApps) {
        & (Join-Path $PSScriptRoot "Update-WingetApps.ps1") -Silent:$Silent
        return
    }

    if ($WindowsActivation) {
        & (Join-Path $PSScriptRoot "Repair-WindowsActivation.ps1") -Silent:$Silent
        return
    }

    if ($ForceOnlineWU -or $ForceWSUSWU) {
        $updateParameters = @{ DeepReset = $DeepReset }
        if ($TargetVersion) {
            $updateParameters.TargetVersion = $TargetVersion
        }
        if ($ForceReboot) {
            $updateParameters.ForceReboot = $true
        }
        if ($NoReboot) {
            $updateParameters.NoReboot = $true
        }
        if ($WsusServer) {
            $updateParameters.WsusServer = $WsusServer
        }
        if ($Silent) {
            $updateParameters.Silent = $true
        }
        # Written without strict mode, which is on here.
        Set-StrictMode -Off
        & (Join-Path $PSScriptRoot $(if ($ForceOnlineWU) { "Force-Online-WU.ps1" } else { "Force-WSUS-Client.ps1" })) @updateParameters
        return
    }

    if ($Audit) {
        # The audit's options given to Start.ps1 go on to it.
        $auditParameters = @{}
        foreach ($name in $auditOptions) {
            if ($PSBoundParameters.ContainsKey($name)) {
                $auditParameters[$name] = $PSBoundParameters[$name]
            }
        }
        # The window is the default; -Console runs it in the terminal, and -NonInteractive always runs
        # headless (the window needs someone), so it stays in the terminal too.
        if ($Gui -or (-not $Console -and -not $NonInteractive)) {
            $auditParameters.Gui = $true
        }
        & (Join-Path $PSScriptRoot "Audit.ps1") @auditParameters
        return
    }

    # A partial report: only some servers (-Only, -Choose).
    $reportParameters = @{}
    if ($Only) {
        $reportParameters.Only = $Only
    }
    if ($Choose) {
        $reportParameters.Choose = $true
    }
    # Runs the report of the client vault picked, even when the report is turned off in the Script Manager.
    if ($MultiClientMode) {
        $reportParameters.MultiClientMode = $true
    }
    # The report also as RTF, next to the Markdown file.
    if ($OutRTF) {
        $reportParameters.OutRTF = $true
    }

    # The Script Manager; with -DebugLog, its Debug log ticked: the reports started there write their debug log.
    if ($Gui) {
        $managerPath = Join-Path $PSScriptRoot "Manager.ps1"
        $manager = Get-Command -Name $managerPath -ErrorAction SilentlyContinue
        if ($DebugLog -and $manager -and $manager.Parameters.ContainsKey('DebugLog')) {
            & $managerPath -DebugLog
        }
        else {
            & $managerPath
        }
        return
    }

    if ($DryRun) {
        & (Join-Path $PSScriptRoot "Report.ps1") -DryRun @reportParameters | Out-Null
        return
    }

    if ($DebugLog) {
        & (Join-Path $PSScriptRoot "Report.ps1") -DebugLog @reportParameters | Out-Null
        return
    }

    if ($reportParameters.Count -gt 0) {
        & (Join-Path $PSScriptRoot "Report.ps1") @reportParameters
        return
    }

    # 3. Run every script in the config unless it was turned off on this computer in Manager.ps1.
    Write-Host "Running scripts..." -ForegroundColor DarkGray
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        throw "Required file not found: '$ConfigPath'. Run .\Start.ps1 again to download it."
    }
    $config = Get-Content -Path $ConfigPath -Raw | ConvertFrom-Json
    $statePath = Join-Path $PSScriptRoot "scripts.local.json"
    $turnedOff = @()
    if (Test-Path $statePath) {
        $turnedOff = @((Get-Content -Path $statePath -Raw | ConvertFrom-Json).PSObject.Properties |
            Where-Object { -not $_.Value } |
            ForEach-Object { $_.Name })
    }

    foreach ($name in $config.Scripts) {
        if ($turnedOff -contains $name) {
            Write-Host "Skipped (turned off): $name"
            continue
        }

        try {
            & (Join-Path $PSScriptRoot $name)
        }
        catch {
            Write-Warning "$name failed: $($_.Exception.Message)"
        }
    }
}
finally {
    if ($AutoClean) {
        Invoke-AutoClean
    }
}
