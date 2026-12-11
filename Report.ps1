[CmdletBinding()]
param(
    [Parameter(HelpMessage = 'Number of days of Commvault backup and restore job history to include.')]
    [ValidateRange(1, 365)]
    [int]$CommvaultJobLookbackDays = 30,

    [Parameter(HelpMessage = 'Preview the report with sample data, without contacting any server.')]
    [switch]$DryRun,

    [Parameter(HelpMessage = 'Also write a debug log: the script line where each failed server stopped, with the call stack.')]
    [switch]$DebugLog,

    [Parameter(HelpMessage = 'Also write the report as RTF (Word, LibreOffice, Outlook), next to the Markdown file.')]
    [switch]$OutRTF,

    [Parameter(HelpMessage = 'Number of servers collected at the same time, each in a PowerShell process of its own (1: one after the other).')]
    [ValidateRange(1, 16)]
    [int]$ThrottleLimit = 4,

    # The modules: iLO, iDRAC, BMC, NAS, StorMagic, VMware, HyperV, Veeam (both Veeam modules), VeeamApi,
    # Commvault (Cloud and on-premises), CommvaultCloud, CommvaultOnPrem, SQL; or a server name or IP
    # address. Tab completes them (the list is the same in Start.ps1).
    [Parameter(HelpMessage = 'Only the servers whose module, module name or server name contains one of these words: iLO, iDRAC, BMC, NAS, StorMagic, VMware, HyperV, Veeam, VeeamApi, Commvault, CommvaultCloud, CommvaultOnPrem, SQL, or a server name or IP address (* and ? also work).')]
    [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete)
            'iLO', 'iDRAC', 'BMC', 'NAS', 'StorMagic', 'VMware', 'HyperV', 'Veeam', 'VeeamApi', 'Commvault', 'CommvaultCloud', 'CommvaultOnPrem', 'SQL' |
                Where-Object { $_ -like "$wordToComplete*" }
        })]
    [string[]]$Only,

    [Parameter(HelpMessage = 'Pick the servers of the report from the list of configured servers.')]
    [switch]$Choose,

    [Parameter(HelpMessage = 'Several clients on this computer: pick the client vault of the report, or create an empty one and configure it.')]
    [switch]$MultiClientMode,

    # Set by Configure.ps1 to preview a configuration it has not saved yet.
    [Parameter(DontShow)]
    [object]$Config,

    [switch]$NoOpen
)

# Builds the report of the client configured on this computer (see Configure.ps1):
# runs every module on its servers and writes <Client>_Report_<yyyy-MM-dd>.md,
# with the section order, titles and groups of the client's report layout. Each server's module
# runs in a PowerShell process of its own, up to -ThrottleLimit (4) at once.
# -DryRun writes <Client>_Report_<yyyy-MM-dd>_sample.md with sample data instead, to see the
# layout quickly: no server, API or saved login is used.
# -Only veeam,sql or -Choose make a partial report of some servers, written to
# <Client>_Report_<yyyy-MM-dd>_part-veeam-sql.md (or _part.md) so the full report stays as it was.
# -DebugLog also writes <Client>_Debug_<yyyy-MM-dd_HHmmss>.log: for each server how long it took and
# its warnings and, when it failed, the error, the script line where it stopped and the call stack,
# then a summary. It contains the client's server names and addresses, so git ignores it like the report.
# -MultiClientMode first asks which client vault to report on, of a computer with several clients
# (see Select-MoseClientVault in helper.ps1).
# -OutRTF also writes the report as <same name>.rtf with ConvertTo-Rtf.ps1 (no Word needed) and opens it
# in the program that opens .rtf files. Alone, that script converts a report already made or edited.

$ErrorActionPreference = 'Stop'
# Start.ps1 hides progress bars to download faster; the modules show theirs.
$ProgressPreference = 'Continue'
. (Join-Path $PSScriptRoot 'helper.ps1')
# Veeam's release pages, for the latest Veeam builds (Get-LatestVersions).
$veeamReleases = Join-Path $PSScriptRoot 'VeeamReleases.ps1'
if (Test-Path -LiteralPath $veeamReleases -PathType Leaf) {
    . $veeamReleases
}

# Servers of a dry run on a computer with no client yet: one per module, at documentation addresses.
function Get-SampleConfig {
    $number = 10
    $sampleTargets = foreach ($module in $MoseModules.Keys) {
        $number++
        $target = [pscustomobject]@{ Module = $module; Server = "192.0.2.$number"; Secret = '' }
        if ($module -like 'Commvault*') {
            $target.Server = ''
            $target.Secret = "MOSE:${module}:1"
        }
        if ($module -in 'VMware', 'HyperV') {
            $target | Add-Member -NotePropertyName Site -NotePropertyValue 'main'
        }
        $target
    }
    return [pscustomobject]@{ Client = 'Sample client'; Targets = @($sampleTargets); Layout = $null }
}

if ($Config) {
    $config = $Config
}
else {
    Open-MoseVault
    if ($MultiClientMode) {
        Select-MoseClientVault
    }
    $config = Get-MoseConfig
    if (-not $config -and $DryRun) {
        Write-Host "This computer has no client configuration yet: the sample report uses one server per module." -ForegroundColor Yellow
        $config = Get-SampleConfig
    }
    elseif (-not $config -or @(Get-MoseProperty $config 'Targets' | Where-Object { $_ }).Count -eq 0) {
        $where = if ($MoseClientVault) { "The client vault $MoseClientVault" } else { 'This computer' }
        Write-Host "$where has $(if ($config) { "no server in the configuration of $($config.Client)" } else { 'no client configuration' }) yet." -ForegroundColor Yellow
        & (Join-Path $PSScriptRoot 'Configure.ps1') -VaultUnlocked -ClientVault $MoseClientVault
        $config = Get-MoseConfig
        if (-not $config) {
            throw "No client configuration was saved, so there is nothing to report. Run .\Start.ps1 -Configure."
        }
        if (@(Get-MoseProperty $config 'Targets' | Where-Object { $_ }).Count -eq 0) {
            throw "The configuration of $($config.Client) has no server, so there is nothing to report. Add them with .\Start.ps1 -Configure$(if ($MultiClientMode) { ' -MultiClientMode' })."
        }
    }
}
if ($DryRun -and @($config.Targets | Where-Object { $_ }).Count -eq 0) {
    Write-Host "No server is configured yet: the sample report uses one server per module." -ForegroundColor Yellow
    $config = [pscustomobject]@{ Client = $config.Client; Targets = (Get-SampleConfig).Targets; Layout = Get-MoseProperty $config 'Layout' }
}
if (-not $DryRun) {
    # Also lists the modules of a configuration saved before Start.ps1 downloaded only those.
    Save-MoseModuleList -Targets @($config.Targets)
}

function Get-TargetCredential {
    param(
        [object]$Target
    )

    $credential = Get-Secret -Vault $MoseVaultName -Name $Target.Secret
    if ($credential -isnot [pscredential]) {
        throw "Secret '$($Target.Secret)' is not a saved login. Run .\Start.ps1 -Configure and add this server again."
    }
    return $credential
}

# Each server's module runs in a PowerShell process of its own (a background job): what a module
# changes for its whole process, like the certificate check or the TLS versions, cannot break the
# others, and several servers run at once (-ThrottleLimit). A run is one server: its job, how much
# of what the job wrote was shown, and the result.
function New-TargetRun {
    param(
        [object]$Section,
        [string]$Title,
        [int]$Index
    )

    [pscustomobject]@{
        Section       = $Section
        Target        = $Section.Target
        Title         = $Title
        # Progress bar Ids of its own, so the bars of servers running at once don't mix.
        ProgressBase  = 10000 * ($Index + 1)
        Job           = $null
        Timer         = $null
        Started       = $null
        LastBarUpdate = [datetime]::MinValue
        Read          = @{ Output = 0; Warning = 0; Information = 0; Progress = 0; Error = 0 }
        Activities    = @{}
        Output        = New-Object System.Collections.Generic.List[object]
        Log           = New-Object System.Collections.Generic.List[string]
        Lines         = @()
        Inventory     = @()
        # A NAS's 2-step verification code, for its next run only: never saved.
        OtpCode       = ''
        Error         = $null
        Status        = ''
        Elapsed       = ''
        Where         = ''
    }
}

# Starts the module of one server in its own process. Logins are read here, where the vault is
# open; Commvault reads and saves its tokens itself, with the vault password asked at the start.
function Start-TargetRun {
    param(
        [object]$Run
    )

    $Run.Started = Get-Date
    $Run.Timer = [System.Diagnostics.Stopwatch]::StartNew()
    $Run.LastBarUpdate = [datetime]::MinValue
    foreach ($stream in @($Run.Read.Keys)) {
        $Run.Read[$stream] = 0
    }
    $Run.Activities.Clear()
    $Run.Output.Clear()
    $Run.Log.Clear()
    $Run.Lines = @()
    $Run.Inventory = @()
    $Run.Error = $null
    Write-Host "Collecting $($Run.Title)..." -ForegroundColor DarkGray

    $target = $Run.Target
    try {
        $credential = $null
        $vaultPassword = $null
        if ($target.Module -like 'Commvault*') {
            # Kept by Open-MoseVault.
            $vaultPassword = Get-Variable -Name MoseVaultPassword -ValueOnly -ErrorAction SilentlyContinue
        }
        elseif ($target.Module -notin 'Veeam', 'HyperV', 'SqlMaint', 'Windows' -or (Get-MoseProperty $target 'Secret')) {
            # Windows (like Veeam/Hyper-V) runs as the current Windows account when no login was saved.
            $credential = Get-TargetCredential $target
        }
        # With -DebugLog, what the server answered goes next to the debug log, for the modules that can write it.
        $dumpPath = ''
        if ($debugLogPath) {
            $dumpPath = $debugLogPath -replace '\.log$', "_$($target.Module)_$((Get-MoseTargetName $target) -replace '[\\/:*?"<>|\s]', '_').log"
        }
        if ($Run.OtpCode) {
            # On a copy, so that the code never reaches the saved configuration.
            $target = $target.PSObject.Copy()
            $target | Add-Member -NotePropertyName OtpCode -NotePropertyValue $Run.OtpCode -Force
            $Run.OtpCode = ''
        }
        $Run.Job = Start-TargetJob -Target $target -Credential $credential -VaultPassword $vaultPassword -DebugDumpPath $dumpPath
    }
    catch {
        $Run.Error = $_
    }
}

function Start-TargetJob {
    param(
        [object]$Target,
        [pscredential]$Credential,
        [securestring]$VaultPassword,
        [string]$DebugDumpPath
    )

    Start-Job -ArgumentList $PSScriptRoot, $Target, $Credential, $config.Client, $CommvaultJobLookbackDays, $VaultPassword, $DebugDumpPath -ScriptBlock {
        param([string]$Folder, [object]$Target, [pscredential]$Credential, [string]$Client, [int]$CommvaultJobLookbackDays, [securestring]$VaultPassword, [string]$DebugDumpPath)

        $ErrorActionPreference = 'Stop'
        # As Start.ps1 does: TLS 1.2 added to the versions allowed, unless Windows chooses them.
        if ([int][Net.ServicePointManager]::SecurityProtocol -ne 0) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        }
        # The module scripts expect to run from their own folder.
        Set-Location -LiteralPath $Folder
        . (Join-Path $Folder 'helper.ps1')
        try {
            if ($VaultPassword) {
                Open-MoseVault -Password $VaultPassword
            }
            $moduleParameters = @{ Target = $Target; Client = $Client; CommvaultJobLookbackDays = $CommvaultJobLookbackDays }
            if ($Credential) {
                $moduleParameters.Credential = $Credential
            }
            if ($DebugDumpPath) {
                $moduleParameters.DebugDumpPath = $DebugDumpPath
            }
            # The Markdown lines, what the module found for the inventory tables (MoseInventory objects),
            # and the device ID a NAS gave for its 2-step verification (MoseNasDeviceId).
            Invoke-MoseModule @moduleParameters | Where-Object { $_ -is [string] -or ($null -ne $_ -and ($_.PSObject.Properties['MoseInventory'] -or $_.PSObject.Properties['MoseNasDeviceId'])) }
        }
        catch {
            ConvertTo-MoseFailure $_
        }
    }
}

# Shows what the module of a running server wrote since the last look: its Write-Host lines,
# warnings and errors with the server's name in front, and its progress bars under one bar for the
# server. Its Write-Host lines, warnings and errors also wait in $Run.Log for the debug log.
function Receive-TargetRun {
    param(
        [object]$Run
    )

    $child = $Run.Job.ChildJobs[0]
    $prefix = "[$($Run.Title)]"
    if (((Get-Date) - $Run.LastBarUpdate).TotalSeconds -ge 1) {
        Write-Progress -Id $Run.ProgressBase -Activity $Run.Title -Status "Running for $($Run.Timer.Elapsed.ToString('m\:ss'))"
        $Run.LastBarUpdate = Get-Date
    }

    for ($i = $Run.Read.Output; $i -lt $child.Output.Count; $i++) {
        $Run.Output.Add($child.Output[$i])
    }
    $Run.Read.Output = $i

    for ($i = $Run.Read.Warning; $i -lt $child.Warning.Count; $i++) {
        $message = $child.Warning[$i].Message
        Write-Warning "$prefix $message"
        $Run.Log.Add("  WARNING: $message")
    }
    $Run.Read.Warning = $i

    for ($i = $Run.Read.Information; $i -lt $child.Information.Count; $i++) {
        # Write-Host lines, with their colours, each on a line of its own.
        $data = $child.Information[$i].MessageData
        $hostParameters = @{ Object = "$prefix $data" }
        if ($null -ne $data -and $data.PSObject.Properties['Message'] -and $data.PSObject.Properties['NoNewLine']) {
            $hostParameters.Object = "$prefix $($data.Message)"
            if ("$($data.ForegroundColor)") {
                $hostParameters.ForegroundColor = "$($data.ForegroundColor)"
            }
            if ("$($data.BackgroundColor)") {
                $hostParameters.BackgroundColor = "$($data.BackgroundColor)"
            }
        }
        Write-Host @hostParameters
        $Run.Log.Add("  $($hostParameters.Object.Substring($prefix.Length + 1))")
    }
    $Run.Read.Information = $i

    for ($i = $Run.Read.Progress; $i -lt $child.Progress.Count; $i++) {
        $record = $child.Progress[$i]
        $id = $Run.ProgressBase + 1 + $record.ActivityId
        $parentId = $Run.ProgressBase
        if ($record.ParentActivityId -ge 0) {
            $parentId = $Run.ProgressBase + 1 + $record.ParentActivityId
        }
        if ("$($record.RecordType)" -eq 'Completed') {
            $Run.Activities.Remove($id)
            Write-Progress -Id $id -ParentId $parentId -Activity $record.Activity -Completed
            continue
        }
        $Run.Activities[$id] = $record.Activity
        $progressParameters = @{
            Id              = $id
            ParentId        = $parentId
            Activity        = $record.Activity
            Status          = if ($record.StatusDescription) { $record.StatusDescription } else { 'Processing' }
            PercentComplete = $record.PercentComplete
        }
        if ($record.CurrentOperation) {
            $progressParameters.CurrentOperation = $record.CurrentOperation
        }
        Write-Progress @progressParameters
    }
    $Run.Read.Progress = $i

    for ($i = $Run.Read.Error; $i -lt $child.Error.Count; $i++) {
        # Errors a module wrote without stopping.
        $message = "$($child.Error[$i])"
        Write-Host "$prefix ERROR: $message" -ForegroundColor Red
        $Run.Log.Add("  ERROR: $message")
    }
    $Run.Read.Error = $i
}

# After the module of a server ended: what it wrote last, its result (the Markdown, or the error
# with where it happened), the line saying how it went, and its block in the debug log.
function Complete-TargetRun {
    param(
        [object]$Run
    )

    if ($Run.Job) {
        Receive-TargetRun $Run
        $state = $Run.Job.State
        $reason = $Run.Job.ChildJobs[0].JobStateInfo.Reason
        foreach ($id in @($Run.Activities.Keys)) {
            Write-Progress -Id $id -Activity $Run.Activities[$id] -Completed
        }
        $Run.Activities.Clear()
        Write-Progress -Id $Run.ProgressBase -Activity $Run.Title -Completed
        Remove-Job -Job $Run.Job -Force
        $Run.Job = $null

        try {
            if ($state -eq 'Failed') {
                throw "The PowerShell process of the module failed: $($reason.Message)"
            }
            # Saved even when the module failed after signing in: the NAS trusts this computer already.
            $device = @($Run.Output | Where-Object { $_ -isnot [string] -and $_.PSObject.Properties['MoseNasDeviceId'] }) | Select-Object -First 1
            if ($device) {
                try {
                    Save-NasDeviceId $Run.Target "$($device.MoseNasDeviceId)"
                }
                catch {
                    Write-Warning "The device ID of $($Run.Target.Server) could not be saved, so its next report asks for a code again: $($_.Exception.Message)"
                }
            }
            $failure = @($Run.Output | Where-Object { $_.PSObject.Properties['MoseFailure'] }) | Select-Object -First 1
            if ($failure) {
                $exception = [System.Exception]::new($failure.Message)
                $exception.Data['MoseLocation'] = $failure.Location
                $exception.Data['MoseDetail'] = @($failure.Detail)
                $exception.Data['RemotingAccessDenied'] = [bool]$failure.RemotingAccessDenied
                $exception.Data['LoginRefused'] = [bool]$failure.LoginRefused
                $exception.Data['UntrustedCertificate'] = "$($failure.UntrustedCertificate)"
                $exception.Data['CertificateSubject'] = "$($failure.CertificateSubject)"
                $exception.Data['OtpRequired'] = [bool]$failure.OtpRequired
                throw $exception
            }
            $Run.Lines = @($Run.Output | Where-Object { $_ -is [string] })
            $Run.Inventory = @($Run.Output | Where-Object { $_ -isnot [string] -and $_.PSObject.Properties['MoseInventory'] })
        }
        catch {
            $Run.Error = $_
        }
    }

    $Run.Elapsed = $Run.Timer.Elapsed.ToString('m\:ss')
    $Run.Where = ''
    if ($Run.Error) {
        $Run.Status = 'FAILED'
        $location = $Run.Error.Exception.Data['MoseLocation']
        if (-not $location) {
            $location = Get-MoseErrorLocation $Run.Error
        }
        if ($location) {
            $Run.Where = " ($location)"
        }
        Write-Warning "$($Run.Title) collection failed: $($Run.Error.Exception.Message)$($Run.Where)"
    }
    else {
        $Run.Status = 'OK'
        Write-Host "$($Run.Title) done in $($Run.Elapsed)." -ForegroundColor DarkGray
    }

    if ($DebugLog) {
        # One block per server, though several ran at once.
        Write-DebugLog "[$($Run.Started.ToString('HH:mm:ss'))] $($Run.Title)"
        if ($Run.Log.Count -gt 0) {
            Write-DebugLog $Run.Log.ToArray()
        }
        if ($Run.Error) {
            Write-DebugLog "  FAILED: $($Run.Error.Exception.Message)$($Run.Where)"
            Write-ErrorDetail $Run.Error
        }
        Write-DebugLog "  $($Run.Status) in $($Run.Elapsed)"
    }
}

# Runs the modules of the servers, at most $ThrottleLimit at once, starting them in report order.
function Invoke-TargetRuns {
    param(
        [object[]]$Runs
    )

    $waiting = New-Object 'System.Collections.Generic.Queue[object]'
    foreach ($run in $Runs) {
        $waiting.Enqueue($run)
    }
    $running = New-Object System.Collections.Generic.List[object]
    try {
        while ($waiting.Count -gt 0 -or $running.Count -gt 0) {
            while ($waiting.Count -gt 0 -and $running.Count -lt $ThrottleLimit) {
                $run = $waiting.Dequeue()
                Start-TargetRun $run
                if ($run.Job) {
                    $running.Add($run)
                }
                else {
                    Complete-TargetRun $run
                }
            }

            $index = 0
            while ($index -lt $running.Count) {
                $run = $running[$index]
                if ($run.Job.State -in 'NotStarted', 'Running') {
                    Receive-TargetRun $run
                    $index++
                }
                else {
                    Complete-TargetRun $run
                    $running.RemoveAt($index)
                }
            }
            if ($running.Count -gt 0) {
                Start-Sleep -Milliseconds 200
            }
        }
    }
    finally {
        # Stopped with Ctrl+C: no module keeps running in the background.
        foreach ($run in $running) {
            if ($run.Job) {
                Remove-Job -Job $run.Job -Force -ErrorAction SilentlyContinue
                Write-Progress -Id $run.ProgressBase -Activity $run.Title -Completed
            }
        }
    }
}

# The servers of the report, in its order and without the hidden sections, as Add-ReportSection
# writes them.
function Get-TargetSections {
    param(
        [object[]]$Sections
    )

    foreach ($section in $Sections) {
        if (-not (Test-ReportSectionShown $section)) {
            continue
        }
        if ($section.Children.Count -gt 0) {
            Get-TargetSections -Sections $section.Children
        }
        if ($section.Target) {
            $section
        }
    }
}

# Sample Markdown of a module for -DryRun, with the headings and tables the module writes,
# so the preview nests the same way as the real report.
function Get-SampleMarkdown {
    param(
        [object]$Target
    )

    $server = Get-MoseTargetName $Target
    switch ($Target.Module) {
        'iLO' {
            @"
- General Health status : OK

| Information               |                                          |
|---------------------------|------------------------------------------|
| Server Name               | SAMPLE-HOST-01                           |
| Product Name              | ProLiant DL380 Gen10                     |
| Server Serial Number      | CZ0000SAMPLE                             |
| iLO Firmware Version      | 2.81 (Jan 01 2026)                       |
| IPv4 Address              | $server                                  |

| Subsystems and Devices    | Status |
|---------------------------|--------|
| Power Supplies            | OK     |
| Fans                      | OK     |
| Memory                    | OK     |

#### Check Controlers Status
| controler ID | PartNumber | Brand | Model | Health | FirmwareVersion |
|-----------|-------|-------|---------------|--------|--------|
| 0 | 000000-B21 | HPE | Smart Array P408i-a | OK | 3.00 |

#### Check Disks  Status
| Disk Slot | Brand| Model |SerialNumber | MediaType| Capacity (GB) | Health |
|-----------|-------|-------|---------|------|------|--------|
| 1I:1:1 | HPE | EG000600JWJNP | SAMPLE01 | HDD | 600 | OK |
| 1I:1:2 | HPE | EG000600JWJNP | SAMPLE02 | HDD | 600 | OK |

#### Check Volumes  Status
| Name | Volume Raid type | Capacity (GB) | Health |
|-----------|-------------|---------------|--------|
| Logical Drive 1 | RAID1 | 558 | OK |
"@
        }
        { $_ -in 'iDRAC', 'BMC' } {
            @"
### Hardware status ($server)
- General Health status : OK

| Information               |                                          |
|---------------------------|------------------------------------------|
| Server Name               | SAMPLE-HOST-02                           |
| Product Name              | Sample server model                      |
| Server Serial Number      | SAMPLE000                                |
| IPv4 Address              | $server                                  |

| Subsystems and Devices    | Status |
|---------------------------|--------|
| Power Supplies            | OK     |
| Fans                      | OK     |
| Storage Controllers       | OK     |
"@
        }
        'NAS' {
            @"
#### Check NAS Synology DS920+ ( $server - SN: SAMPLE000) :
| disk | status | model | size_total | SMART status |
|------|--------|-------|------------|--------------|
| Drive 1 | normal | ST4000VN006 | 4 TB | normal |
| Drive 2 | normal | ST4000VN006 | 4 TB | normal |

- :white_check_mark: All disk normal!
- NAS version : DSM 7.2.2

| volume | status | Available | Used |
|--------|--------|-----------|------|
| volume_1 | normal | 2.4 TB | 1.2 TB |

``````NasVolume
| Volume (in TB) | free | used |
|----------------|------|------|
| volume_1       | 2.4 | 1.2 |
``````
"@
        }
        'StorMagic' {
            @"
## Check Stormagic
### System
#### Licences Info
- License Key: SAMPLE-0000
- Status: Valid
#### System Info
- hostname: sample-vsa-01
- version: 6.3
#### Targets
| Name | State | Size (Tb) | Sessions |
|------|-------|-----------|----------|
| sample-target-01 | Synchronized | 2 | 2 |
"@
        }
        'VMware' {
            @"
### VMware

### ESXi hosts

#### esx-01.sample.local
| Hardware            |                                 |
|---------------------|---------------------------------|
| Manufacturer        | Sample vendor                   |
| Memory              | 256  GB                         |
| Overall  Status     | green                           |

| Configuration    |                                         |
|------------------|-----------------------------------------|
| ESX Version      | 8.0.3 - 24022510                        |
| vMotion          | True                                    |
### Check Host Esx
| Host | CPU Model | Speed | # Cores | CPU usage % | # Memory GB | Memory usage % |
|------|-----------|-------|---------|-------------|-------------|----------------|
| esx-01.sample.local | Intel Xeon Gold 6230 | 2100 | 40 | 23 | 256 | 61 |
### Datastore Capacity
| Name | # VMs total | Capacity MiB | Provisioned GB | In Use MiB | Free MiB | Free % |
|------|-------------|--------------|----------------|------------|----------|--------|
| datastore1 | 12 | 3814400 | 2900 | 2500000 | 1314400 | 34 |
| datastore2 | 5 | 1907200 | 1100 | 1430400 | 476800 | 25 |

``````Volbarstacked
| Disk % | datastore1 | datastore2 |
|--------|------------|------------|
| Free   |  34        |  25        |
``````
### Vm Info
| Name | Power state | CPU | RAM GB | Provisioned RAM GB | Consumed RAM  MiB | Consumed RAM  % | OS |
|------|-------------|-----|--------|--------------------|-------------------|-----------------|----|
| SAMPLE-VM-01 | :green_circle: | 4 | 16 | 16 | 9 | 56 | Microsoft Windows Server 2022 |
| SAMPLE-VM-02 | :green_circle: | 2 | 8 | 8 | 3 | 38 | Ubuntu Linux (64-bit) |

- (1) guest Memory usage
- (2) Esxi Memory usage
### Vm Storage $(Get-Date -Format 'dd/MM/yyyy')
| Disk | Capacity GB | Free GB | Free % |
|------|-------------|---------|--------|
| SAMPLE-VM-01 C:\ | 100 | 38 | 38 |
| SAMPLE-VM-02 / | 50 | 31 | 62 |

``````Volbarstacked
|Disk (%) | SAMPLE-VM-01 C:\  |SAMPLE-VM-02 /  |
|--------|--------|--------|
| $(Get-Date -Format 'dd/MM/yyyy')  |  38       |  62       |
``````
### Snapshot
| VM | Name | Created | Size GB |
|----|------|---------|---------|
| SAMPLE-VM-01 | before-update | 2026-01-01 | 4 |
"@
        }
        'HyperV' {
            $date = Get-Date -Format 'dd/MM/yyyy'
            @"
### Hyper-V
- Failover cluster: sample-cluster, 2 node(s)

### Hyper-V hosts

#### HV-NODE-01
| Hardware            |                                  |
|---------------------|----------------------------------|
| Manufacturer        | Sample vendor |
| Model               | Sample server model |
| CPU                 | 32 cores ( 2 x Intel Xeon Gold 6338 ), 64 logical CPUs |
| Memory              | 512 GB |

| Configuration    |                                         |
|------------------|-----------------------------------------|
| OS               | Windows Server 2022 Datacenter 21H2 (20348.2849) |
| Live migration   | True |
| Virtual machines | 2 |

#### HV-NODE-02
| Hardware            |                                  |
|---------------------|----------------------------------|
| Manufacturer        | Sample vendor |
| Model               | Sample server model |
| CPU                 | 32 cores ( 2 x Intel Xeon Gold 6338 ), 64 logical CPUs |
| Memory              | 512 GB |

### Check Host Hyper-V
| Host | CPU Model | Speed | # Cores | CPU usage % | # Memory GB | Memory usage % |
|------|-----------|-------|---------|-------------|-------------|----------------|
| HV-NODE-01 | Intel Xeon Gold 6338 | 2000 | 32 | 18 | 301 | 59 |
| HV-NODE-02 | Intel Xeon Gold 6338 | 2000 | 32 | 12 | 188 | 37 |

### Cluster Shared Volumes
| Name | # VMs total | Capacity GB | Provisioned GB | In Use GB | Free GB | Free % |
|------|-------------|-------------|----------------|-----------|---------|--------|
| Cluster Disk 1 | 2 | 4096 | 1100 | 2700 | 1396 | 34 |

``````Volbarstacked
| Disk % | Cluster Disk 1 |
|--------|------------|
| Free   |  34        |
``````

### Vm Info
| Name | Host | State | CPU | RAM GB | Dynamic memory | Memory demand GB | Memory demand % | Generation | OS |
|------|------|-------|-----|--------|----------------|------------------|-----------------|------------|----|
| SAMPLE-VM-01 | HV-NODE-01 | ON | 4 | 16 | False | 9.2 | 58 | 2 | Windows Server 2022 Standard |
| SAMPLE-VM-02 | HV-NODE-02 | ON | 2 | 6.1 | True | 5.4 | 89 | 2 | Ubuntu 22.04 LTS |

- Memory demand: memory the guest asks for, against the RAM assigned to it
- OS: reported by the integration services, empty when they do not run

### Vm Disks $date
| Disk | Type | Size GB | File GB | Free % |
|------|------|---------|---------|--------|
| SAMPLE-VM-01 SAMPLE-VM-01.vhdx | Dynamic | 127 | 61.4 | 52 |
| SAMPLE-VM-02 SAMPLE-VM-02.vhdx | Dynamic | 64 | 22.8 | 64 |

- Free %: room left before a dynamic disk reaches its size; a fixed disk always uses its full size

``````Volbarstacked
|Disk (%) | SAMPLE-VM-01 SAMPLE-VM-01.vhdx  |SAMPLE-VM-02 SAMPLE-VM-02.vhdx  |
|--------|--------|--------|
| $date  |  52       |  64       |
``````

### Checkpoint $date
| VM | Name | Type | Created | Age (days) |
|----|------|------|---------|------------|
| SAMPLE-VM-01 | Before update | Production | $((Get-Date).AddDays(-12)) | 12 :warning: |

### Replica
| VM | Mode | State | Health | Replica server | Last replication |
|----|------|-------|--------|----------------|------------------|
| SAMPLE-VM-01 | Primary | Replicating | :white_check_mark: Normal | hv-dr-01.sample.local | $((Get-Date).AddMinutes(-5)) |
"@
        }
        { $_ -in 'Veeam', 'VeeamApi' } {
            @"
## Check Backup Veeam VM's:
- Veeam version: 13.1.2.57
- :white_check_mark: Veeam Updater: service running, last activity $((Get-Date).AddHours(-3).ToString('yyyy-MM-dd HH:mm'))
- :white_check_mark: Veeam license expires in 200 days (2027-05-20)

### Backup jobs

#### Daily backup (sample)
|$(Get-Date -Format 'dd/MM/yyyy') 22:00:10||||||Success|2 of 2 VMs processed |
|---|---|---|-----|---|----|----|----|
|Success|2| Start time |22:00:10| Total   size |1,2 TB |Backup size |420 GB|
|Warning|0| End time   |22:41:03| Data   read  |700 GB |Dedupe      |1,8x|
|Error|0| Duration     |00:40:53| Transferred  |362 GB |Compression |1,9x|

##### Details
| Name | Status | Start time | End time | Size | Read | Transferred | Duration |
|------|--------|------------|----------|------|------|-------------|----------|
| SAMPLE-VM-01 | Success | 22:00:10 | 22:41:03 | 600 GB | 349,8 GB | 181 GB | 00:40:53 |
| SAMPLE-VM-02 | Success | 22:00:12 | 22:35:40 | 600 GB | 350,2 GB | 181 GB | 00:35:28 |

### Check Backup Copy

#### Offsite copy (sample)
| Result |  |
|----|----|
| Status |  Success :white_check_mark: |
| Start | $(Get-Date -Format 'dd/MM/yyyy') 23:00:00 |
| Duration |  00:12:30 |

##### Details
| Name | Last Copy   | copy health | Number of RP |
|------|-------------|-------------|--------------|
| SAMPLE-VM-01 | $(Get-Date -Format 'dd/MM/yyyy') 23:12:30 | :white_check_mark: Ok | 7 |

### SureBackup verification

#### Weekly verification (sample)

| Last run | Result | State | Duration |
|---|---|---|---|
| $(Get-Date -Format 'dd/MM/yyyy') 06:00:00 | Success | Stopped | 00:25:00 |

##### VM verification details
| VM | Status |
|---|---|
| SAMPLE-VM-01 | Success |
"@
            # The REST API module also shows the repositories.
            if ($Target.Module -eq 'VeeamApi') {
                @"

### Repositories
| Name | Type | Host | Path | Capacity | Free | Used | Free space |
|------|------|------|------|----------|------|------|------------|
| Default Backup Repository | WinLocal | veeam-01.sample.local | D:\Backup | 4,00 TB | 1,60 TB | 2,40 TB | 40 % :white_check_mark: |
"@
            }
        }
        { $_ -in 'CommvaultCloud', 'CommvaultOnPrem' } {
            # Same job status table as New-JobStatusTable, over the last 7 days.
            $english = [cultureinfo]::GetCultureInfo('en-US')
            $days = @(6..0 | ForEach-Object { (Get-Date).Date.AddDays(-$_).ToString('ddd MMM d', $english) })
            $sampleJobTable = @(
                "| Job Status | $($days -join ' | ') |"
                "|---|$((@($days | ForEach-Object { '---:' })) -join '|')|"
                '| Completed | 5 | 5 | 5 | 5 | 5 | 4 | 2 |'
                '| Completed with Errors or Warnings | 0 | 0 | 0 | 0 | 0 | 0 | 0 |'
                '| Failed | 0 | 0 | 1 | 0 | 0 | 0 | 0 |'
                '| Killed | 0 | 0 | 0 | 0 | 0 | 0 | 0 |'
                '| Committed | 0 | 0 | 0 | 0 | 0 | 0 | 0 |'
            ) -join "`r`n"
            @"
# Commvault Health Report - $server - sample

## License and Subscription Usage

### Microsoft 365 licenses

| License | Used | Purchased |
|---|---:|---:|
| Users | 42 | 50 |

## Protected Item Health and SLA

SLA period: 1 day. 23 of 25 protected items met the SLA, 2 missed.

``````SLA
| Protected items within the SLA | Met | Missed |
|---|---|---|
| All protected items | 23 | 2 |
| File System | 9 | 2 |
| Virtual Server | 14 | 0 |
``````

| Client | Workload | Protected item | SLA status | Last completed backup |
|---|---|---|---|---|
| sample-client | File System | default | Met | 2026-01-01 22:00 |
| sample-client | File System | data | Missed (last backup 3.2 days ago) | 2025-12-29 22:00 |

## Job History

### Last 7 Days Summary

Jobs are counted on the day they started; today is partial.

``````CommVaultJob
$sampleJobTable
``````

$sampleJobTable
| Total | 5 | 5 | 6 | 5 | 5 | 4 | 2 |
| Success Rate (%) | 100 | 100 | 83.3 | 100 | 100 | 100 | 100 |

### Last 30 days Overview

- Data protected: 1.2 TB

#### Summary per Protected Item

| Client | Protected item | Jobs | Successful | Failed | Success rate |
|---|---|---:|---:|---:|---:|
| sample-client | default | 30 | 30 | 0 | 100% |

#### Jobs Not Completed Successfully

| Job ID | Client | Status | Reason |
|---:|---|---|---|
| All jobs in this period completed successfully. | | | |
"@
        }
        'SqlMaint' {
            $today = (Get-Date).ToString('dd/MM/yyyy')
            $yesterday = (Get-Date).AddDays(-1).ToString('dd/MM/yyyy')
            @"
## Maintenance plan - 16 Days:
| Date       | Severity | Plan Name |
|------------|----------|-----------|
| $today | Success :white_check_mark: | Daily maintenance (sample) |
| $today | Success :white_check_mark: | Weekly maintenance (sample) |
| $yesterday | error :x: | Daily maintenance (sample) - Reorganize Index 4hr |
"@
        }
        'Windows' {
            $installed = (Get-Date).AddDays(-6).ToString('yyyy-MM-dd')
            @"
## System

| Field | Value |
|---|---|
| Host name | SAMPLE-SRV-01 |
| Domain / workgroup | sample.local |
| Operating system | Microsoft Windows Server 2022 Standard (21H2) |
| Build | 20348.2849 |
| Installed on | 2024-03-18 |
| Uptime | 12 day(s), since 2026-01-01 08:30 |
| Machine | HPE ProLiant DL380 Gen10 |
| Memory | 64 GB |

## Updates

- **Last update installed:** KB5034770 ($installed)
- **Installed in the last 30 days:** 3
- **Reboot pending:** :green_circle: no
- **Pending updates:** :yellow_circle: 1

| Update | KB | Severity |
|---|---|---|
| 2026-01 Cumulative Update for Windows Server 2022 | KB5034771 | Important |

## Disks

| Drive | Label | Size (GB) | Free (GB) | Used % |  |
|---|---|---:|---:|---:|---|
| C: | System | 120 | 48 | 60 | :green_circle: |
| D: | Data | 500 | 70 | 86 | :yellow_circle: |

## Security

- **Antivirus (Microsoft Defender):** :green_circle: real-time on, signatures 1 day(s) old (updated $installed), last quick scan $installed
- **Firewall:** :green_circle: Domain on, Private on, Public on

## Access

- **Local administrators:** SAMPLE\Administrator, SAMPLE\itadmin

| Account | Last logon |
|---|---|
| SAMPLE\itadmin | 2026-01-12 09:14 |

## Installed software

Installed programs (most recent 2 of 142):

| Name | Version | Publisher |
|---|---|---|
| Veeam Backup & Replication Console | 12.3.0.310 | Veeam Software |
| Google Chrome | 131.0.6778.86 | Google LLC |
"@ -replace ':green_circle:', '&#x1F7E2;' -replace ':yellow_circle:', '&#x1F7E0;' -replace ':red_circle:', '&#x1F534;'
        }
        'Linux' {
            @"
## System

| Field | Value |
|---|---|
| Host name | sample-lnx-01 |
| Distribution | Ubuntu 22.04.4 LTS |
| Kernel | 5.15.0-91-generic |
| Uptime | 34 day(s) |

## Updates

- **Package manager:** APT (Debian/Ubuntu)
- **Pending updates:** :yellow_circle: 7 update(s) available
- **Last update:** 2026-01-05 03:12
- **Reboot required:** :green_circle: no

## Disks

| Mount | Type | Size (GB) | Free (GB) | Used % |  |
|---|---|---:|---:|---:|---|
| / | ext4 | 50 | 18 | 62 | :green_circle: |
| /var | ext4 | 100 | 12 | 88 | :yellow_circle: |

## Security

- **Firewall:** :green_circle: ufw active
- **fail2ban:** active
- **SELinux:** n/a

## Access

- **Sudo / wheel members:** itadmin, ansible

## Installed packages

Installed packages (first 2 of 1843):

| Package | Version |
|---|---|
| openssh-server | 1:8.9p1-3ubuntu0.10 |
| nginx | 1.18.0-6ubuntu14.4 |
"@ -replace ':green_circle:', '&#x1F7E2;' -replace ':yellow_circle:', '&#x1F7E0;' -replace ':red_circle:', '&#x1F534;'
        }
        default {
            "_No sample data for module '$($Target.Module)'._"
        }
    }
}

# Sample of what a module gives the inventory tables for -DryRun, as its modules write it.
function Get-SampleInventory {
    param(
        [object]$Target
    )

    $server = Get-MoseTargetName $Target
    switch ($Target.Module) {
        'iLO' {
            [pscustomobject]@{ MoseInventory = 'Machine'; Source = 'iLO'; Name = 'esx-01.sample.local'; Brand = 'HPE'; Model = 'ProLiant DL380 Gen10'; Serial = 'CZSAMPLE01'
                ProductId = 'P00000-B21'; Bios = 'U30 v2.90 (01/01/2026)'; Server = $server
            }
        }
        'iDRAC' {
            [pscustomobject]@{ MoseInventory = 'Machine'; Source = 'iDRAC'; Name = 'esx-02.sample.local'; Brand = 'Dell Inc.'; Model = 'PowerEdge R650'; Serial = 'SAMPLE02'
                ProductId = 'SAMPLE02'; Bios = '1.10.2'; Server = $server
            }
        }
        { $_ -in 'BMC', 'HyperV' } {
            [pscustomobject]@{ MoseInventory = 'Machine'; Source = $Target.Module; Name = 'HV-NODE-01'; Brand = 'Lenovo'; Model = 'ThinkSystem SR650'; Serial = 'J300SAMP'
                ProductId = ''; Bios = 'IVE1'; Server = $server
            }
            if ($Target.Module -eq 'HyperV') {
                [pscustomobject]@{ MoseInventory = 'Service'; Machine = 'HV-NODE-01'; MachineSerial = 'J300SAMP'; Name = 'Host Hyper-V'; Version = 'Windows Server 2022 Datacenter 21H2 (20348.2849)'
                    Product = 'Windows'; Build = '20348.2849'; Server = $server
                }
            }
        }
        'VMware' {
            [pscustomobject]@{ MoseInventory = 'Machine'; Source = 'VMware'; Name = 'esx-01.sample.local'; Brand = 'HPE'; Model = 'ProLiant DL380 Gen10'; Serial = 'CZSAMPLE01'
                ProductId = ''; Bios = 'U30'; Server = $server
            }
            [pscustomobject]@{ MoseInventory = 'Service'; Machine = 'esx-01.sample.local'; MachineSerial = 'CZSAMPLE01'; Name = 'Host VMware'; Version = '8.0.3, 24022510'
                Product = 'ESXi'; ProductVersion = '8.0.3'; Build = '24022510'; Server = $server
            }
            foreach ($vm in @(
                    @('SAMPLE-VM-01', 'Production (sample)', 'Windows 2022'),
                    @('SAMPLE-VM-02', 'Production (sample)', 'CentOS 9'),
                    @('SAMPLE-VM-01_AC', 'Acceptance (sample)', 'Windows 2019'),
                    @('SAMPLE-VSA-01', 'StorMagic (sample)', 'Red Hat Enterprise Linux 8'))) {
                [pscustomobject]@{ MoseInventory = 'VM'; Name = $vm[0]; Folder = $vm[1]; Os = $vm[2]; Host = 'esx-01.sample.local'; Server = $server }
            }
        }
        'StorMagic' {
            [pscustomobject]@{ MoseInventory = 'Service'; Machine = 'SAMPLE-VSA-01'; Name = 'StorMagic sVSAN'; Version = '6.3.U1.52061'; Product = 'StorMagic'
                Support = 'Platinum'; SupportEnd = (Get-Date).AddYears(1).ToString('yyyy-MM-dd'); Assumed = $false; Server = $server
            }
            [pscustomobject]@{ MoseInventory = 'Service'; Machine = 'SAMPLE-WITNESS'; Name = 'StorMagic NSH'; Version = '6.3.U1.52061'; Product = 'StorMagic'; Assumed = $true; Server = $server }
        }
        'NAS' {
            [pscustomobject]@{ MoseInventory = 'Machine'; Source = 'NAS'; Name = 'SAMPLE-NAS'; Brand = 'Synology'; Model = 'RS2418+'; Serial = 'SAMPLESN01'; ProductId = ''; Bios = ''; Server = $server }
            [pscustomobject]@{ MoseInventory = 'Service'; Machine = 'SAMPLE-NAS'; MachineSerial = 'SAMPLESN01'; Name = 'NAS storage'; Version = 'DSM 7.3.2-86009'; Product = 'DSM'
                UpToDate = $true; Latest = ''; Server = $server
            }
        }
        { $_ -in 'Veeam', 'VeeamApi' } {
            [pscustomobject]@{ MoseInventory = 'Software'; Name = 'Veeam'; Version = '13.1.2.57'; Product = 'Veeam'; Purpose = 'Backup and restore'; Server = $server }
        }
        'SqlMaint' {
            [pscustomobject]@{ MoseInventory = 'Software'; Name = 'msSQL'; Version = '2019 CU20 (15.0.4298.1)'; Purpose = 'SQL database (with Always On)'; Server = $server }
        }
    }
}

# Moves the headings of a module under its server heading, however deep the server is in the
# sections: the heading levels the module uses, in order, become $TopLevel, $TopLevel + 1...
# whatever level each module starts at. With -DropTitle, a first line that is a heading only
# repeats the server title and is removed.
function Set-MarkdownHeadingLevel {
    param(
        [string]$Markdown,
        [int]$TopLevel,
        [switch]$DropTitle
    )

    $lines = [System.Collections.Generic.List[string]]($Markdown.Trim() -split '\r?\n')
    if ($DropTitle -and $lines[0] -match '^#{1,6}\s') {
        $lines.RemoveAt(0)
    }

    $headings = @()
    $fence = $null
    for ($i = 0; $i -lt $lines.Count; $i++) {
        # A # line inside a code block is not a heading.
        if ($lines[$i] -match '^\s{0,3}(`{3,}|~{3,})') {
            if (-not $fence) {
                $fence = $matches[1][0]
            }
            elseif ($matches[1][0] -eq $fence) {
                $fence = $null
            }
            continue
        }
        if (-not $fence -and $lines[$i] -match '^(#{1,6})\s+(.*?)\s*$') {
            $headings += [pscustomobject]@{ Index = $i; Level = $matches[1].Length; Text = $matches[2] }
        }
    }

    $levels = @($headings | ForEach-Object Level | Sort-Object -Unique)
    $headingIndexes = @{}
    # A heading goes at most one level below the one before it: Markdown has no gaps (### then #####).
    $previousLevel = $TopLevel - 1
    foreach ($heading in $headings) {
        $level = [Math]::Min($TopLevel + [array]::IndexOf($levels, $heading.Level), $previousLevel + 1)
        $lines[$heading.Index] = Format-MoseHeading -Level $level -Text $heading.Text
        $headingIndexes[$heading.Index] = $true
        $previousLevel = $level
    }
    return Add-MarkdownSpacing -Lines $lines -HeadingIndexes $headingIndexes
}

# Number of cells in a Markdown table row.
function Get-MarkdownCellCount {
    param(
        [string]$Row
    )

    $cells = $Row.Trim() -replace '^\|', '' -replace '\|$', ''
    return @($cells -split '\|').Count
}

# Markdown needs a blank line around a heading, a table, a --- rule and a ``` block, or it shows
# them as plain text (and turns text followed by --- into a heading); the modules often leave none.
# Adds them, keeps one blank line where there were several, gives a table's |---| row as many
# columns as its header (a table is not shown otherwise), and leaves the inside of ``` blocks
# (the graphs) as written.
function Add-MarkdownSpacing {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [hashtable]$HeadingIndexes
    )

    $result = New-Object System.Collections.Generic.List[string]
    $previous = 'blank'
    $fence = $null
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        if ($fence) {
            $result.Add($line)
            if ($line -match '^\s{0,3}(`{3,}|~{3,})\s*$' -and $matches[1][0] -eq $fence) {
                $fence = $null
                $previous = 'fence'
            }
            continue
        }

        if ($line -match '^\s{0,3}(`{3,}|~{3,})') {
            $kind = 'fence'
            $fence = $matches[1][0]
        }
        elseif (-not $line.Trim()) {
            $kind = 'blank'
        }
        elseif ($HeadingIndexes.ContainsKey($i)) {
            $kind = 'heading'
        }
        elseif ($line -match '^\s*\|') {
            $kind = 'table'
            $next = $i + 1
            if ($previous -ne 'table' -and $next -lt $Lines.Count -and $Lines[$next] -match '^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$') {
                $columns = Get-MarkdownCellCount $line
                if ((Get-MarkdownCellCount $Lines[$next]) -ne $columns) {
                    $Lines[$next] = '|' + ((@(1..$columns | ForEach-Object { '---' })) -join '|') + '|'
                }
            }
        }
        elseif ($line -match '^\s{0,3}(-{3,}|\*{3,}|_{3,})\s*$') {
            $kind = 'rule'
        }
        else {
            $kind = 'text'
        }

        if ($kind -eq 'blank') {
            if ($previous -ne 'blank') {
                $result.Add('')
                $previous = 'blank'
            }
            continue
        }
        $separate = $kind -in 'heading', 'fence', 'rule' -or $previous -in 'heading', 'fence', 'rule' -or
            (($kind -eq 'table') -ne ($previous -eq 'table'))
        if ($previous -ne 'blank' -and $separate) {
            $result.Add('')
        }
        $result.Add($line)
        $previous = $kind
    }
    return ($result -join [Environment]::NewLine).Trim()
}

# A group is shown when it has text, or when one of its sections is shown; a table when it has
# something to show.
function Test-ReportSectionShown {
    param(
        [object]$Section
    )

    if ($Section.Hide) {
        return $false
    }
    if ($Section.Table) {
        return [bool]$inventoryTables[$Section.Table]
    }
    if ($Section.Target -or $Section.Text) {
        return $true
    }
    return @($Section.Children | Where-Object { Test-ReportSectionShown $_ }).Count -gt 0
}

# Lines of the -DebugLog file. Written here rather than by a transcript, which a module
# (PowerCLI) can stop.
function Write-DebugLog {
    param(
        [string[]]$Line
    )

    if ($debugLogPath) {
        Add-Content -LiteralPath $debugLogPath -Value $Line -Encoding UTF8
    }
}

# For -DebugLog: the error, the statement that failed and the calls that led to it. An error of a
# module comes from its own process with these already worked out.
function Write-ErrorDetail {
    param(
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    $lines = @($ErrorRecord.Exception.Data['MoseDetail'])
    if ($lines.Count -eq 0 -or $null -eq $lines[0]) {
        $lines = @(Get-MoseErrorDetail $ErrorRecord)
    }
    $lines | ForEach-Object { Write-Host $_ -ForegroundColor Yellow }
    Write-DebugLog $lines
}

# Veeam and Hyper-V given by IP address: PowerShell remoting needs the address in TrustedHosts and
# an explicit login. Offers to set what is missing before the server runs, instead of failing. The
# Veeam REST API module uses remoting for SureBackup only, when the Veeam console is not on this computer.
function Confirm-RemotingAccess {
    param(
        [object]$Target
    )

    $server = $Target.Server
    $remoting = $Target.Module -in 'Veeam', 'HyperV'
    if ($Target.Module -eq 'VeeamApi') {
        $remoting = -not (Get-Module -ListAvailable -Name 'Veeam.Backup.PowerShell' -ErrorAction SilentlyContinue) -and
            -not (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Veeam\Backup and Replication\Console\Veeam.Backup.PowerShell\Veeam.Backup.PowerShell.psd1'))
    }
    if (-not $remoting -or -not (Test-MoseIPAddress $server) -or -not [Environment]::UserInteractive) {
        return
    }
    $trusted = Test-MoseTrustedHost $server
    $secret = Get-MoseProperty $Target 'Secret'
    if ($trusted -and $secret) {
        return
    }

    $use = if ($Target.Module -eq 'VeeamApi') { 'PowerShell remoting, which reads SureBackup on the Veeam server,' } else { 'PowerShell remoting' }
    Write-Host "$server is an IP address: $use only connects to it when it is in this computer's TrustedHosts and a login is given." -ForegroundColor Yellow
    try {
        $name = [System.Net.Dns]::GetHostEntry($server).HostName
    }
    catch {
        $name = ''
    }
    if ($name -and $name -ne $server) {
        Write-Host "Its name is $($name). Configured by that name instead (.\Start.ps1 -Configure), Kerberos needs neither and checks the server's identity." -ForegroundColor Yellow
    }
    if (-not $trusted) {
        [void](Confirm-MoseTrustedHost $server)
    }
    if ($secret -or -not (Read-YesNo "Enter a Windows login for $server now? It is saved for the next reports")) {
        return
    }
    [void](Save-TargetLogin $Target)
}

# Asks for the login of a server and saves it with the client configuration. Returns $true when
# one was entered.
function Save-TargetLogin {
    param(
        [object]$Target,
        [string]$UserName = '',
        [string]$Use = 'PowerShell remoting'
    )

    $server = $Target.Server
    $message = "$($MoseModules[$Target.Module].Label) $server, $($Use): DOMAIN\user, or $server\user for an account of the server itself"
    $credential = if ($UserName) { Get-Credential -Message $message -UserName $UserName } else { Get-Credential -Message $message }
    if (-not $credential) {
        return $false
    }
    $secretName = "$($MoseSecretPrefix)$($Target.Module):$server"
    Set-Secret -Vault $MoseVaultName -Name $secretName -Secret $credential
    if ($Target.PSObject.Properties['Secret']) {
        $Target.Secret = $secretName
    }
    else {
        $Target | Add-Member -NotePropertyName Secret -NotePropertyValue $secretName
    }
    if ($configFromVault) {
        Save-MoseConfig -Client $config.Client -Targets @($config.Targets) -Layout (Get-MoseProperty $config 'Layout') `
            -Software @(Get-MoseProperty $config 'Software' | Where-Object { $_ }) -Machines @(Get-MoseProperty $config 'Machines' | Where-Object { $_ })
        Write-Host "Saved the login for $server in the client configuration." -ForegroundColor Green
    }
    return $true
}

# After a Veeam or Hyper-V server refused the login over PowerShell remoting: why, and the offer
# to enter another one. Returns $true when one was entered, to try once more.
function Request-RemotingLogin {
    param(
        [object]$Target
    )

    if ($Target.Module -notin 'Veeam', 'HyperV' -or -not [Environment]::UserInteractive) {
        return $false
    }
    $server = $Target.Server
    $account = "$env:USERDOMAIN\$env:USERNAME (this Windows session)"
    $userName = ''
    if (Get-MoseProperty $Target 'Secret') {
        $userName = (Get-TargetCredential $Target).UserName
        $account = $userName
    }
    Write-Host "$server refused the login $account over PowerShell remoting. Check:" -ForegroundColor Yellow
    Write-Host "  - the user name with its domain: DOMAIN\user, or $server\user for an account of the server itself, and the password;" -ForegroundColor Yellow
    Write-Host "  - the account is an administrator of $server, or a member of its Remote Management Users group;" -ForegroundColor Yellow
    Write-Host "  - a local account other than the built-in Administrator also needs LocalAccountTokenFilterPolicy = 1 on $server." -ForegroundColor Yellow
    if (-not (Read-YesNo "Enter another login for $server and try again?")) {
        return $false
    }
    return (Save-TargetLogin $Target -UserName $userName)
}

# After the Veeam REST API refused the login (the module said why): the offer to enter another one.
function Request-ApiLogin {
    param(
        [object]$Target
    )

    if (-not [Environment]::UserInteractive) {
        return $false
    }
    $userName = ''
    if (Get-MoseProperty $Target 'Secret') {
        $userName = (Get-TargetCredential $Target).UserName
    }
    if (-not (Read-YesNo "Enter another login for $($Target.Server) and try again?")) {
        return $false
    }
    return (Save-TargetLogin $Target -UserName $userName -Use 'Veeam account with a Veeam role')
}

# The certificate of a server that this computer does not trust: the offer to trust it, by its
# thumbprint, for this server only. Returns $true when it was saved, to try once more.
function Request-CertificateTrust {
    param(
        [object]$Target,
        [string]$Thumbprint,
        [string]$Subject
    )

    if (-not [Environment]::UserInteractive) {
        return $false
    }
    $server = $Target.Server
    Write-Host "This computer does not trust the certificate of $server ($Subject)." -ForegroundColor Yellow
    Write-Host "  SHA-1 thumbprint: $Thumbprint" -ForegroundColor Yellow
    Write-Host "  Compare it with the certificate on the server first: anyone in between could show another one." -ForegroundColor Yellow
    if (-not (Read-YesNo "Trust this certificate for $server and try again?" $false)) {
        return $false
    }
    if ($Target.PSObject.Properties['CertificateThumbprint']) {
        $Target.CertificateThumbprint = $Thumbprint
    }
    else {
        $Target | Add-Member -NotePropertyName CertificateThumbprint -NotePropertyValue $Thumbprint
    }
    if ($configFromVault) {
        Save-MoseConfig -Client $config.Client -Targets @($config.Targets) -Layout (Get-MoseProperty $config 'Layout') `
            -Software @(Get-MoseProperty $config 'Software' | Where-Object { $_ }) -Machines @(Get-MoseProperty $config 'Machines' | Where-Object { $_ })
        Write-Host "Saved the certificate of $server in the client configuration." -ForegroundColor Green
    }
    return $true
}

# The device ID a NAS gave when it trusted this computer with a 2-step verification code: kept with
# the NAS in the client configuration, so that its next reports need no code.
function Save-NasDeviceId {
    param(
        [object]$Target,
        [string]$DeviceId
    )

    if ($Target.PSObject.Properties['NasDeviceId']) {
        $Target.NasDeviceId = $DeviceId
    }
    else {
        $Target | Add-Member -NotePropertyName NasDeviceId -NotePropertyValue $DeviceId
    }
    if ($configFromVault) {
        Save-MoseConfig -Client $config.Client -Targets @($config.Targets) -Layout (Get-MoseProperty $config 'Layout') `
            -Software @(Get-MoseProperty $config 'Software' | Where-Object { $_ }) -Machines @(Get-MoseProperty $config 'Machines' | Where-Object { $_ })
        Write-Host "$($Target.Server) now trusts this computer: saved in the client configuration, the next reports need no code." -ForegroundColor Green
    }
}

# A NAS whose account has 2-step verification: its code, for one more run. Returns $true when one
# was entered.
function Request-NasOtpCode {
    param(
        [object]$Run
    )

    if (-not [Environment]::UserInteractive) {
        return $false
    }
    $server = $Run.Target.Server
    $userName = (Get-TargetCredential $Run.Target).UserName
    Write-Host "$server asks for the 2-step verification code of $userName. With it, the NAS trusts this computer and the next reports need no code." -ForegroundColor Yellow
    $code = "$(Read-Host "Code from the authenticator app for $userName on $server (Enter to skip)")".Trim() -replace '\s', ''
    if (-not $code) {
        return $false
    }
    $Run.OtpCode = $code
    return $true
}

# After a server failed for a reason the user can fix here (a refused login, an untrusted
# certificate, a 2-step verification code): the offer to fix it. Returns $true when the server
# should run again.
function Request-RunRetry {
    param(
        [object]$Run
    )

    $data = $Run.Error.Exception.Data
    try {
        if ($data['RemotingAccessDenied']) {
            return (Request-RemotingLogin $Run.Target)
        }
        if ($data['UntrustedCertificate']) {
            return (Request-CertificateTrust $Run.Target $data['UntrustedCertificate'] $data['CertificateSubject'])
        }
        if ($data['LoginRefused']) {
            return (Request-ApiLogin $Run.Target)
        }
        if ($data['OtpRequired']) {
            return (Request-NasOtpCode $Run)
        }
    }
    catch {
        Write-Warning "Could not offer to fix $($Run.Title): $($_.Exception.Message)"
    }
    return $false
}

# The rows of the Subscriptions page exported from Commvault Cloud as CSV (Service, Type, Start
# date, End date, Purchased, Used, Summary).
function Read-CommvaultSubscriptions {
    param(
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "There is no file $Path."
    }
    $rows = @(Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Csv)
    if ($rows.Count -eq 0 -or -not $rows[0].PSObject.Properties['Service']) {
        throw "$Path is not the Subscriptions page exported from Commvault Cloud: it has no Service column."
    }
    return $rows
}

# The subscriptions as a table, an end date within 45 days marked.
function Format-CommvaultSubscriptions {
    param(
        [object[]]$Rows,
        [datetime]$Exported
    )

    $stale = if ($Exported -lt (Get-Date).AddDays(-31)) { ' :warning: Export it again for the next report.' } else { '' }
    $columns = @($Rows[0].PSObject.Properties.Name)
    $lines = @(
        "Commvault Cloud gives no license data to this account, so they come from its Subscriptions page, exported on $($Exported.ToString('yyyy-MM-dd')).$stale"
        ''
        "| $($columns -join ' | ') |"
        "|$(@($columns | ForEach-Object { '---' }) -join '|')|"
    )
    foreach ($row in $Rows) {
        $cells = foreach ($column in $columns) {
            $cell = Format-InventoryCell (Get-MoseProperty $row $column)
            $end = [datetime]::MinValue
            if ($column -eq 'End date' -and [datetime]::TryParse($cell, [cultureinfo]::GetCultureInfo('en-US'), [System.Globalization.DateTimeStyles]::None, [ref]$end)) {
                $daysLeft = ($end.Date - (Get-Date).Date).Days
                if ($daysLeft -lt 0) { $cell += ' :no_entry:' } elseif ($daysLeft -le 45) { $cell += ' :warning:' }
            }
            $cell
        }
        $lines += "| $($cells -join ' | ') |"
    }
    return $lines -join "`r`n"
}

# Commvault Cloud gives no license rows to its tenants' accounts, not even an administrator's: the
# module then marks its license text, replaced here by the Subscriptions page exported as CSV. A
# copy of the export is kept next to the scripts, one per Commvault Cloud, and asked for again when
# it is older than 25 days (the report is monthly). Returns the module's lines.
function Add-CommvaultSubscriptions {
    param(
        [object]$Run
    )

    $pattern = '(?s)<!-- MOSE:CommvaultSubscriptions -->\r?\n(.*?)\r?\n<!-- /MOSE:CommvaultSubscriptions -->'
    if (-not @($Run.Lines | Where-Object { $_ -match $pattern })) {
        return $Run.Lines
    }
    $file = Join-Path $PSScriptRoot "Subscriptions_$((Get-MoseTargetName $Run.Target) -replace '[\\/:*?"<>|\s]', '_').csv"
    $saved = Get-Item -LiteralPath $file -ErrorAction SilentlyContinue
    if ([Environment]::UserInteractive -and (-not $saved -or $saved.LastWriteTime -lt (Get-Date).AddDays(-25))) {
        $why = if ($saved) { "The Subscriptions export kept for $($Run.Title) is from $($saved.LastWriteTime.ToString('yyyy-MM-dd'))." } else { "$($Run.Title) gives no license data to this account." }
        Write-Host "$why For its licenses, export the Subscriptions page of Commvault Cloud as CSV." -ForegroundColor Yellow
        while ($true) {
            $path = "$(Read-Host -Prompt 'Path of the exported CSV (Enter to skip)')".Trim().Trim('"')
            if (-not $path) {
                break
            }
            try {
                [void](Read-CommvaultSubscriptions $path)
                Copy-Item -LiteralPath $path -Destination $file -Force
                $saved = Get-Item -LiteralPath $file
                Write-Host "Kept a copy for the next reports: $file" -ForegroundColor Green
                break
            }
            catch {
                Write-Warning $_.Exception.Message
            }
        }
    }
    $text = ''
    if ($saved) {
        try {
            $text = Format-CommvaultSubscriptions -Rows @(Read-CommvaultSubscriptions $file) -Exported $saved.LastWriteTime
            Write-DebugLog "  $($Run.Title): licenses from $file, exported $($saved.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))"
        }
        catch {
            Write-Warning "The Subscriptions export of $($Run.Title) could not be read: $($_.Exception.Message)"
        }
    }
    foreach ($line in $Run.Lines) {
        $match = [regex]::Match($line, $pattern)
        if (-not $match.Success) {
            $line
            continue
        }
        # Without an export, the module's own text.
        $replacement = if ($text) { $text } else { $match.Groups[1].Value }
        $line.Substring(0, $match.Index) + $replacement + $line.Substring($match.Index + $match.Length)
    }
}

# Table cells must not contain a | or a line break.
function Format-InventoryCell {
    param($Value)
    return ("$Value" -replace '\|', '/' -replace '\r?\n', ' ').Trim()
}

# The latest version of each product the Physical System table checks: latest-versions.json,
# shipped with MOSE (Updated says when it was written), and with -Online, for the products of the
# report ($Inventory), the ESXi builds virten.net publishes and the Windows builds of Microsoft's
# release information, and the Veeam builds of Veeam's KB2680, when this computer can reach them.
# StorMagic publishes no list of its versions, so a newer one read on a server of the report is the
# latest known. Veeam: the newest build of each major version (12, 13), as Version ([version]), Date
# and Kb (kb4738), these two empty from latest-versions.json.
function Get-LatestVersions {
    param(
        [switch]$Online,
        [object[]]$Inventory
    )

    $latest = [pscustomobject]@{ Updated = ''; ESXi = @{}; StorMagic = ''; DSM = @{}; Windows = @{}; Veeam = @{} }
    try {
        $file = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'latest-versions.json') -Raw -ErrorAction Stop | ConvertFrom-Json
        $latest.Updated = "$(Get-MoseProperty $file 'Updated')"
        $latest.StorMagic = "$(Get-MoseProperty $file 'StorMagic')"
        foreach ($product in 'ESXi', 'DSM', 'Windows', 'Veeam') {
            $releases = Get-MoseProperty $file $product
            $table = $latest.$product
            if ($releases) {
                foreach ($property in $releases.PSObject.Properties) {
                    $table[$property.Name] = $property.Value
                }
            }
        }
        foreach ($major in @($latest.Veeam.Keys)) {
            $version = $null
            if ([version]::TryParse("$($latest.Veeam[$major])", [ref]$version)) {
                $latest.Veeam[$major] = [pscustomobject]@{ Version = $version; Date = $null; Kb = '' }
            }
            else {
                $latest.Veeam.Remove($major)
            }
        }
    }
    catch {
        Write-Warning "latest-versions.json could not be read, so the versions are not checked: $($_.Exception.Message)"
    }
    $products = @($Inventory | ForEach-Object { Get-MoseProperty $_ 'Product' })
    if ($Online -and 'Veeam' -in $products) {
        try {
            if (-not (Get-Command Get-VeeamBuildList -ErrorAction SilentlyContinue)) {
                throw 'VeeamReleases.ps1 is missing: run .\Start.ps1 -UpdateOnly.'
            }
            $builds = Get-VeeamLatestBuilds -Builds @(Get-VeeamBuildList -TimeoutSec 15)
            foreach ($major in $builds.Keys) {
                $latest.Veeam[$major] = [pscustomobject]@{ Version = $builds[$major].Version; Date = $builds[$major].Date; Kb = $builds[$major].Kb }
            }
        }
        catch {
            Write-Host "Veeam's build list (KB2680) could not be read, so the latest Veeam builds are those of latest-versions.json ($($latest.Updated)): $($_.Exception.Message)" -ForegroundColor DarkGray
        }
    }
    if ($Online -and 'ESXi' -in $products) {
        try {
            $answer = Invoke-RestMethod -Uri 'https://www.virten.net/repo/esxiReleases.json' -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
            $builds = Get-EsxiLatestBuilds -Releases @($answer.data.esxiReleases)
            foreach ($minor in $builds.Keys) {
                $latest.ESXi[$minor] = $builds[$minor]
            }
        }
        catch {
            Write-Host "virten.net could not be reached, so the latest ESXi builds are those of latest-versions.json ($($latest.Updated)): $($_.Exception.Message)" -ForegroundColor DarkGray
        }
    }
    if ($Online -and 'Windows' -in $products) {
        try {
            $page = Invoke-WebRequest -Uri 'https://learn.microsoft.com/en-us/windows/release-health/windows-server-release-info' -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
            $builds = Get-WindowsLatestBuilds -Html "$($page.Content)"
            foreach ($release in $builds.Keys) {
                $latest.Windows[$release] = $builds[$release]
            }
        }
        catch {
            Write-Host "Microsoft's Windows Server release information could not be reached, so the latest Windows builds are those of latest-versions.json ($($latest.Updated)): $($_.Exception.Message)" -ForegroundColor DarkGray
        }
    }
    # 6.3.U1.52061: the build, at the end, grows with every version.
    foreach ($service in @($Inventory | Where-Object { (Get-MoseProperty $_ 'Product') -eq 'StorMagic' })) {
        $knownBuild = if ($latest.StorMagic -match '(\d+)$') { [int]$Matches[1] } else { 0 }
        $version = "$(Get-MoseProperty $service 'Version')".Trim()
        if ($version -match '(\d+)$' -and [int]$Matches[1] -gt $knownBuild) {
            $latest.StorMagic = $version
        }
    }
    return $latest
}

# The latest build of each ESXi release (8.0...) in virten.net's list, on its newest update line
# (8.0.3): a later patch of an older line, like 8.0 Update 2f after Update 3k, is not the latest.
function Get-EsxiLatestBuilds {
    param(
        [object[]]$Releases
    )

    $latest = @{}
    foreach ($release in $Releases) {
        $minor = "$(Get-MoseProperty $release 'minorRelease')"
        $build = 0
        # Not ESXi for ARM (8.0ARM).
        if ($minor -notmatch '^\d+\.\d+$' -or -not [int]::TryParse("$(Get-MoseProperty $release 'build')", [ref]$build)) {
            continue
        }
        if ("$(Get-MoseProperty $release 'patchRelease')" -match '^ESXi[_-](\d+\.\d+\.\d+)') {
            $line = [version]$Matches[1]
        }
        elseif ("$(Get-MoseProperty $release 'releaseLevel')" -match '(\d+)\.(\d+)\.\d+ Update (\d+)') {
            $line = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
        }
        else {
            $line = [version]"$minor.0"
        }
        $current = $latest[$minor]
        if (-not $current -or $line -gt $current.Line -or ($line -eq $current.Line -and $build -gt $current.Build)) {
            # ESXi 6 hosts say 6.7.0 whatever their update, so their version is the release's.
            $version = if ($line.Major -lt 7) { "$minor.0" } else { "$line" }
            $latest[$minor] = [pscustomobject]@{ Version = $version; Build = $build; Line = $line }
        }
    }
    return $latest
}

# The latest build of each Windows Server release (20348...) in Microsoft's release information
# page: the newest monthly security update of its update history (update type B, 20348.5773), the
# newest of its hotpatch calendar when that is a hotpatch, which a hotpatched server runs instead in
# the months between two restarts, and a newer out-of-band update (OOB) when there is one. An OOB
# fixes one issue and is often only in the Microsoft Update Catalog, never offered by Windows Update
# or WSUS, and the optional previews (C, D) are not needed either: a server is up to date with the
# B, and the report only names the OOB. A release without any B row takes its newest build.
function Get-WindowsLatestBuilds {
    param(
        [string]$Html
    )

    $monthly = @{}
    $newest = @{}
    $outOfBand = @{}
    $calendar = @{}
    foreach ($table in [regex]::Matches($Html, '(?s)<table[^>]*\bid="(historyTable|HotpatchCalendar)_[^"]*"[^>]*>(.*?)</table>')) {
        foreach ($row in [regex]::Matches($table.Groups[2].Value, '(?s)<tr[^>]*>(.*?)</tr>')) {
            $cell = [regex]::Match($row.Groups[1].Value, '<td[^>]*>\s*(\d{4,5})\.(\d+)\s*</td>')
            if (-not $cell.Success) {
                continue
            }
            $release = $cell.Groups[1].Value
            $patch = [int]$cell.Groups[2].Value
            if ($table.Groups[1].Value -eq 'historyTable') {
                # The Update type column: 2026-11 B, 2026-11 OOB, 2026-10 D...
                $type = [regex]::Match($row.Groups[1].Value, '<td[^>]*>\s*\d{4}-\d{2}\s+([A-Za-z]+)\s*</td>').Groups[1].Value.ToUpperInvariant()
                $kb = [regex]::Match($row.Groups[1].Value, '\bKB\d{6,8}\b').Value
                $entry = [pscustomobject]@{ Patch = $patch; Kb = $kb }
                if (-not $newest.ContainsKey($release) -or $patch -gt $newest[$release].Patch) {
                    $newest[$release] = $entry
                }
                if ($type -eq 'B' -and (-not $monthly.ContainsKey($release) -or $patch -gt $monthly[$release].Patch)) {
                    $monthly[$release] = $entry
                }
                if ($type -eq 'OOB' -and (-not $outOfBand.ContainsKey($release) -or $patch -gt $outOfBand[$release].Patch)) {
                    $outOfBand[$release] = $entry
                }
            }
            elseif (-not $calendar.ContainsKey($release) -or $patch -gt $calendar[$release].Patch) {
                # A Hotpatch month, or a Baseline (Restart) one: the update every server gets.
                $calendar[$release] = [pscustomobject]@{ Patch = $patch; IsHotpatch = $row.Groups[1].Value -match '>\s*Hotpatch\s*<' }
            }
        }
    }
    $latest = @{}
    foreach ($release in $newest.Keys) {
        $reference = if ($monthly.ContainsKey($release)) { $monthly[$release] } else { $newest[$release] }
        $build = [pscustomobject]@{ Build = "$release.$($reference.Patch)"; Patch = $reference.Patch; Hotpatch = ''; OutOfBand = ''; OutOfBandKb = '' }
        if ($outOfBand.ContainsKey($release) -and $outOfBand[$release].Patch -gt $reference.Patch) {
            $build.OutOfBand = "$release.$($outOfBand[$release].Patch)"
            $build.OutOfBandKb = $outOfBand[$release].Kb
        }
        if ($calendar.ContainsKey($release) -and $calendar[$release].IsHotpatch) {
            $build.Hotpatch = "$release.$($calendar[$release].Patch)"
        }
        $latest[$release] = $build
    }
    return $latest
}

# The mark after a service's version: :white_check_mark: when it is the latest of its product,
# :warning: with the latest one when it is not, :question: when that is not known. The NAS module
# finds it for its DSM (UpToDate); the others are compared with $Latest (Get-LatestVersions).
function Get-VersionMark {
    param(
        [object]$Service,
        [object]$Latest
    )

    $upToDate = Get-MoseProperty $Service 'UpToDate'
    $newer = "$(Get-MoseProperty $Service 'Latest')"
    $version = "$(Get-MoseProperty $Service 'Version')"
    # After the up-to-date mark: a newer update that is not needed (Windows out-of-band).
    $note = ''
    switch ("$(Get-MoseProperty $Service 'Product')") {
        'ESXi' {
            $hostVersion = $null
            $build = 0
            if ([version]::TryParse("$(Get-MoseProperty $Service 'ProductVersion')", [ref]$hostVersion) -and [int]::TryParse("$(Get-MoseProperty $Service 'Build')", [ref]$build)) {
                $newest = $Latest.ESXi["$($hostVersion.Major).$($hostVersion.Minor)"]
                if ($newest) {
                    $upToDate = ($hostVersion.Major -lt 7 -or $hostVersion -ge [version]"$($newest.Version)") -and $build -ge [int]$newest.Build
                    $newer = "$($newest.Version), $($newest.Build)"
                }
            }
        }
        'StorMagic' {
            # 6.3.U1.52061: the build, at the end, grows with every version.
            if ($Latest.StorMagic -match '(\d+)$') {
                $newestBuild = [int]$Matches[1]
                if ($version -match '(\d+)$') {
                    $upToDate = [int]$Matches[1] -ge $newestBuild
                    $newer = $Latest.StorMagic
                }
            }
        }
        'Windows' {
            # 20348.2849: the release (Windows Server 2022) and its patch level (UBR).
            if ("$(Get-MoseProperty $Service 'Build')" -match '^(\d+)\.(\d+)$') {
                $release = $Matches[1]
                $patch = [int]$Matches[2]
                $newest = $Latest.Windows[$release]
                # latest-versions.json gives the build, Microsoft's page the build and the latest hotpatch.
                $newestBuild = if ($newest -is [string]) { $newest } else { "$(Get-MoseProperty $newest 'Build')" }
                if ($newestBuild -match '\.(\d+)$') {
                    $upToDate = $patch -ge [int]$Matches[1] -or "$(Get-MoseProperty $newest 'Hotpatch')" -eq "$release.$patch"
                    $newer = $newestBuild
                }
                # An out-of-band update after the monthly one: named, but not needed (see Get-WindowsLatestBuilds).
                $outOfBand = "$(Get-MoseProperty $newest 'OutOfBand')"
                if ($outOfBand -match '\.(\d+)$' -and $patch -lt [int]$Matches[1]) {
                    $kb = "$(Get-MoseProperty $newest 'OutOfBandKb')"
                    $link = if ($kb) { ", [$kb](https://support.microsoft.com/help/$($kb -replace '^KB', ''))" } else { '' }
                    $note = "out-of-band $outOfBand$link`: only for the issue it fixes"
                }
            }
        }
        'Veeam' {
            # 13.1.2.57: the latest of Veeam 13, and a note when a newer major version is out.
            $check = Get-VeeamLatestCheck -Version $version -Latest $Latest
            if ($check) {
                $upToDate = $check.UpToDate
                $newer = "$($check.Latest.Version)"
                if ($check.UpToDate -and $check.Newest) {
                    $note = "Veeam $($check.Newest.Version) is out"
                }
            }
        }
        'DSM' {
            if ($upToDate -isnot [bool]) {
                $installed = ConvertTo-DsmVersion $version
                if ($installed -and $Latest.DSM.ContainsKey("$($installed.Major)")) {
                    $newest = ConvertTo-DsmVersion "$($Latest.DSM["$($installed.Major)"])"
                    if ($newest) {
                        $upToDate = $installed.Build -gt $newest.Build -or ($installed.Build -eq $newest.Build -and $installed.Update -ge $newest.Update)
                        $newer = "$($Latest.DSM["$($installed.Major)"])"
                    }
                }
            }
        }
    }
    if (-not $version.Trim()) {
        return ''
    }
    if ($upToDate -isnot [bool]) {
        return ':question:'
    }
    if ($upToDate) {
        if ($note) {
            return ":white_check_mark: ($note)"
        }
        return ':white_check_mark:'
    }
    if ($newer) {
        return ":warning: (latest $newer)"
    }
    return ':warning: (an update is available)'
}

# A Veeam version (13.1.2.57) against the latest builds (Get-LatestVersions): Latest, the newest build
# of its major version; UpToDate; Newest, the newest build of a newer major version when there is one.
# $null when the version is not a full build or its major version is not known.
function Get-VeeamLatestCheck {
    param(
        [string]$Version,
        [object]$Latest
    )

    $installed = $null
    if (-not [version]::TryParse("$Version".Trim(), [ref]$installed) -or $installed.Revision -lt 0) {
        return $null
    }
    $sameMajor = $Latest.Veeam["$($installed.Major)"]
    if (-not $sameMajor) {
        return $null
    }
    $newest = @($Latest.Veeam.Values | Where-Object { $_.Version.Major -gt $installed.Major } | Sort-Object -Property Version -Descending | Select-Object -First 1)
    return [pscustomobject]@{
        Latest   = $sameMajor
        UpToDate = $installed -ge $sameMajor.Version
        Newest   = if ($newest) { $newest[0] } else { $null }
    }
}

# The line that follows a Veeam section's "- Veeam version: ..." line: whether that is the latest build
# of its major version, as Veeam's KB2680 lists them, and the newest release of a newer one. A major
# version is an upgrade to plan, so being on the latest build of 12 is up to date.
function Format-VeeamLatestLine {
    param(
        [string]$Version,
        [object]$Latest
    )

    $check = Get-VeeamLatestCheck -Version $Version -Latest $Latest
    if (-not $check) {
        return ''
    }
    $describe = {
        param($Build)
        $details = @()
        if ($Build.Date) {
            $details += ([datetime]$Build.Date).ToString('yyyy-MM-dd')
        }
        if ($Build.Kb) {
            $details += "[$($Build.Kb.ToUpperInvariant())](https://www.veeam.com/$($Build.Kb))"
        }
        if ($details) { "$($Build.Version) ($($details -join ', '))" } else { "$($Build.Version)" }
    }
    $line = if ($check.UpToDate) {
        "- :white_check_mark: Veeam is up to date: $Version is the latest build of Veeam $($check.Latest.Version.Major)"
    }
    else {
        "- :warning: Veeam update available: $(& $describe $check.Latest)"
    }
    if ($check.Newest) {
        $line += "; newest release: Veeam $(& $describe $check.Newest)"
    }
    return $line
}

# A Veeam section's lines with the latest-version line (Format-VeeamLatestLine) after its version line.
function Add-VeeamLatestLine {
    param(
        [object[]]$Lines,
        [object]$Latest
    )

    foreach ($text in $Lines) {
        if ($text -isnot [string]) {
            $text
            continue
        }
        [regex]::Replace($text, '(?m)^- Veeam version: (\d+\.\d+\.\d+\.\d+)\b[^\r\n]*', {
                param($match)
                $added = Format-VeeamLatestLine -Version $match.Groups[1].Value -Latest $Latest
                if ($added) { "$($match.Value)`n$added" } else { $match.Value }
            }, 'None', [timespan]::FromSeconds(5))
    }
}

# An end date of the warranty or support column, dd/MM/yyyy as in the rest of the report, with
# :white_check_mark: more than 60 days before it, :warning: in the last 60 days, :x: once past.
function Format-EndDate {
    param(
        [string]$Date
    )

    $end = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$end)) {
        return $Date
    }
    $days = ($end - (Get-Date).Date).Days
    $mark = if ($days -gt 60) { ':white_check_mark:' } elseif ($days -ge 0) { ':warning:' } else { ':x:' }
    return "$($end.ToString('dd/MM/yyyy')) $mark"
}

# A machine's name without its domain (esxi01.example.local is esxi01); an IP address stays whole.
function Get-ShortMachineName {
    param(
        [string]$Name
    )

    $Name = $Name.Trim()
    if (-not $Name -or (Test-MoseIPAddress $Name)) {
        return $Name
    }
    return ($Name -split '\.')[0]
}

# A serial number, or '' for the placeholders of machines that have none.
function Get-MachineSerial {
    param(
        [string]$Serial
    )

    $Serial = $Serial.Trim()
    if ($Serial -match '^(0+|N/?A|None|Not Specified|To be filled by O\.E\.M\.|Default string|System Serial Number|\?)$') {
        return ''
    }
    return $Serial
}

# The row of the Physical System table for a machine, by its serial number, else its name: a new
# one when there is none yet (unless -NoNew). A serial number also finds the machine that has it as
# Product ID, and a Product ID the machine that has it as serial number: Dell's iDRAC gives the
# board's serial number, with the service tag as Product ID, and VMware gives either as the serial
# number. A Product ID never finds another one: HPE's is the part number of the model.
function Get-MachineRow {
    param(
        [System.Collections.Generic.List[object]]$Rows,
        [string]$Name,
        [string]$Serial,
        [string]$ProductId,
        [switch]$NoNew
    )

    $found = $null
    if ($Serial) {
        $found = $Rows | Where-Object { $_.Serials -contains $Serial -or $_.ProductIds -contains $Serial } | Select-Object -First 1
    }
    if (-not $found -and $ProductId) {
        $found = $Rows | Where-Object { $_.Serials -contains $ProductId } | Select-Object -First 1
    }
    if (-not $found -and $Name) {
        $found = $Rows | Where-Object { $_.Names -contains $Name } | Select-Object -First 1
    }
    if (-not $found) {
        if ($NoNew) {
            return $null
        }
        $found = [pscustomobject]@{
            Names      = New-Object System.Collections.Generic.List[string]
            Serials    = New-Object System.Collections.Generic.List[string]
            ProductIds = New-Object System.Collections.Generic.List[string]
            Sources    = New-Object System.Collections.Generic.List[object]
            Services   = New-Object System.Collections.Generic.List[object]
            Line       = $null
        }
        $Rows.Add($found)
    }
    if ($Name -and $found.Names -notcontains $Name) {
        $found.Names.Add($Name)
    }
    if ($Serial -and $found.Serials -notcontains $Serial) {
        $found.Serials.Add($Serial)
    }
    if ($ProductId -and $found.ProductIds -notcontains $ProductId) {
        $found.ProductIds.Add($ProductId)
    }
    return $found
}

# The first of these objects that has a value for $Field.
function Get-FirstValue {
    param(
        [object[]]$Objects,
        [string]$Field
    )

    foreach ($object in $Objects) {
        $value = "$(Get-MoseProperty $object $Field)".Trim()
        if ($value) {
            return $value
        }
    }
    return ''
}

# The Physical System table: a row per machine with the services it runs below each other, from
# what the modules read of it, merged by serial number (or Dell service tag) or name. The hardware is
# as the iLO, iDRAC or BMC reads it, the name as VMware, Hyper-V or the NAS does. A StorMagic VSA is a
# VM: it goes to the host that runs it (from the VMware VMs), with the name of its witness in the
# first column. The witness gets a row of its own only when a module reads it or a configuration
# line names it. The lines entered in the configuration (Configure.ps1, I) give the warranty and
# what no module reads; a line that matches no machine is a machine of its own, in a full report only.
function Get-PhysicalSystemMarkdown {
    param(
        [object[]]$Inventory,
        [object[]]$MachineLines,
        [object]$Latest,
        [switch]$Partial
    )

    $vmHosts = @{}
    foreach ($vm in @($Inventory | Where-Object { $_.MoseInventory -eq 'VM' })) {
        $vmHost = Get-ShortMachineName "$(Get-MoseProperty $vm 'Host')"
        if ($vmHost) {
            $vmHosts[(Get-ShortMachineName "$($vm.Name)")] = $vmHost
        }
    }

    # The StorMagic witnesses, by the StorMagic server that read them with their VSAs, and the names of
    # the machines the report knows otherwise.
    $witnesses = @{}
    foreach ($item in @($Inventory | Where-Object { $_.MoseInventory -eq 'Service' -and "$(Get-MoseProperty $_ 'Product')" -eq 'StorMagic' -and "$($_.Name)" -match 'NSH' })) {
        $server = "$(Get-MoseProperty $item 'Server')"
        $witness = Get-ShortMachineName "$(Get-MoseProperty $item 'Machine')"
        if (-not $witnesses.ContainsKey($server)) {
            $witnesses[$server] = New-Object System.Collections.Generic.List[string]
        }
        if ($witness -and $witnesses[$server] -notcontains $witness) {
            $witnesses[$server].Add($witness)
        }
    }
    $knownMachines = @(@($Inventory | Where-Object { $_.MoseInventory -eq 'Machine' } | ForEach-Object { Get-ShortMachineName "$($_.Name)" }) +
        @($MachineLines | Where-Object { $_ } | ForEach-Object { Get-ShortMachineName "$(Get-MoseProperty $_ 'Name')" }) | Where-Object { $_ })

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($item in $Inventory) {
        if ($item.MoseInventory -eq 'Machine') {
            $row = Get-MachineRow -Rows $rows -Name (Get-ShortMachineName "$($item.Name)") -Serial (Get-MachineSerial "$($item.Serial)") `
                -ProductId (Get-MachineSerial "$(Get-MoseProperty $item 'ProductId')")
            $row.Sources.Add($item)
        }
        elseif ($item.MoseInventory -eq 'Service') {
            $name = Get-ShortMachineName "$(Get-MoseProperty $item 'Machine')"
            $serial = Get-MachineSerial "$(Get-MoseProperty $item 'MachineSerial')"
            if (-not $serial -and $vmHosts.ContainsKey($name)) {
                $name = $vmHosts[$name]
            }
            # A witness is shown on the line of its VSAs, unless the report knows it as a machine.
            if ("$(Get-MoseProperty $item 'Product')" -eq 'StorMagic' -and "$($item.Name)" -match 'NSH' -and -not $serial -and $name -notin $knownMachines) {
                continue
            }
            if (-not $name -and -not $serial) {
                continue
            }
            $row = Get-MachineRow -Rows $rows -Name $name -Serial $serial
            # Once per machine; read on its own server rather than assumed from another one.
            $index = -1
            for ($i = 0; $i -lt $row.Services.Count; $i++) {
                if ("$($row.Services[$i].Name)" -eq "$($item.Name)") {
                    $index = $i
                }
            }
            if ($index -lt 0) {
                $row.Services.Add($item)
            }
            elseif ((Get-MoseProperty $row.Services[$index] 'Assumed') -and -not (Get-MoseProperty $item 'Assumed')) {
                $row.Services[$index] = $item
            }
        }
    }
    foreach ($line in @($MachineLines | Where-Object { $_ })) {
        $name = Get-ShortMachineName "$(Get-MoseProperty $line 'Name')"
        $serial = Get-MachineSerial "$(Get-MoseProperty $line 'Serial')"
        if ($name -or $serial) {
            $row = Get-MachineRow -Rows $rows -Name $name -Serial $serial -NoNew:$Partial
            if ($row -and -not $row.Line) {
                $row.Line = $line
            }
        }
    }
    if ($rows.Count -eq 0) {
        return ''
    }

    $redfish = 'iLO', 'iDRAC', 'BMC'
    $hostSources = 'VMware', 'HyperV', 'NAS'
    $text = "| System name | Brand | Model | Serial number | Product ID | BIOS version | Services | Services version | Warranty expiration date |`n|---|---|---|---|---|---|---|---|---|"
    foreach ($row in $rows) {
        $line = $row.Line
        $hardware = @($row.Sources | Where-Object { $_.Source -in $redfish }) + @($row.Sources | Where-Object { $_.Source -notin $redfish }) + @($line | Where-Object { $_ })
        $named = @($row.Sources | Where-Object { $_.Source -in $hostSources }) + @($row.Sources | Where-Object { $_.Source -notin $hostSources })
        $name = Get-FirstValue @($line | Where-Object { $_ }) 'Name'
        if (-not $name) {
            $name = Get-ShortMachineName (Get-FirstValue $named 'Name')
        }
        if (-not $name -and $row.Names.Count -gt 0) {
            $name = $row.Names[0]
        }
        if (-not $name) {
            # Known only by its serial number, e.g. an iDRAC or iLO that reports no host name (the OS
            # tells it none) for a server no other module reads: the address of the board.
            $board = @($row.Sources | Where-Object { "$(Get-MoseProperty $_ 'Server')" }) | Select-Object -First 1
            if ($board) {
                $name = "$(Get-MoseProperty $board 'Server') ($(Get-MoseProperty $board 'Source'))"
            }
        }
        $brand = (Get-FirstValue $hardware 'Brand') -replace ',?\s+Inc\.?$', '' -replace '^Hewlett Packard Enterprise$', 'HPE' -replace '^Hewlett-Packard$', 'HP'
        $serial = Get-MachineSerial (Get-FirstValue $hardware 'Serial')
        $machineCells = @($name, $brand, (Get-FirstValue $hardware 'Model'), $serial, (Get-FirstValue $hardware 'ProductId'), (Get-FirstValue $hardware 'Bios'))

        # Per service: what goes in the first column (a VSA's witness), its name, version, and the
        # support of the service (StorMagic) or the warranty of the machine.
        $serviceName = Get-FirstValue @($line | Where-Object { $_ }) 'Service'
        $entries = New-Object System.Collections.Generic.List[object]
        for ($i = 0; $i -lt $row.Services.Count; $i++) {
            $service = $row.Services[$i]
            $shownName = if ($i -eq 0 -and $serviceName) { $serviceName } else { "$($service.Name)" }
            $versionCell = ("$(Get-MoseProperty $service 'Version')".Trim() + ' ' + (Get-VersionMark $service $Latest)).Trim()
            $support = ''
            $supportEnd = "$(Get-MoseProperty $service 'SupportEnd')"
            if ($supportEnd) {
                $support = ("$(Get-MoseProperty $service 'Support') - Expires $(Format-EndDate $supportEnd)" -replace '^ - ', '')
            }
            $label = ''
            if ("$(Get-MoseProperty $service 'Product')" -eq 'StorMagic' -and "$($service.Name)" -notmatch 'NSH') {
                $label = @($witnesses["$(Get-MoseProperty $service 'Server')"]) -join ', '
            }
            $entries.Add(@($label, $shownName, $versionCell, $support))
        }
        if ($entries.Count -eq 0 -and $serviceName) {
            $entries.Add(@('', $serviceName, '', ''))
        }
        $warranty = ''
        $warrantyEnd = "$(Get-MoseProperty $line 'WarrantyEnd')"
        if ($warrantyEnd) {
            $warranty = Format-EndDate $warrantyEnd
        }
        $note = "$(Get-MoseProperty $line 'WarrantyNote')".Trim()
        if ($note) {
            $warranty = if ($warranty) { "$warranty ($note)" } else { $note }
        }
        if ($entries.Count -eq 0 -or ($warranty -and $entries[0][3])) {
            $entries.Insert(0, @('', '', '', ''))
        }
        if ($warranty) {
            $entries[0][3] = $warranty
        }

        for ($i = 0; $i -lt $entries.Count; $i++) {
            $entry = $entries[$i]
            if ($i -eq 0) {
                # The first line has the machine's name in the first column: a witness goes with the service.
                $cells = @($machineCells) + @($(if ($entry[0]) { "$($entry[1]) (witness $($entry[0]))" } else { $entry[1] }), $entry[2], $entry[3])
            }
            else {
                # Said to be the witness, so that it is not read as the name of a machine running the service.
                $cells = @($(if ($entry[0]) { "witness $($entry[0])" } else { '' }), '', '', '', '', '') + @($entry[1], $entry[2], $entry[3])
            }
            $cells = @($cells | ForEach-Object { Format-InventoryCell $_ })
            $text += "`n| $($cells -join ' | ') |"
        }
    }
    return $text
}

# The inventory tables ($MoseInventoryTables), each placed in the report by its layout entry, from
# what the modules found ($Inventory): Physical System (Get-PhysicalSystemMarkdown), Virtual System,
# the VMs of the VMware modules in a table per VM folder, and Software, Veeam and msSQL as their
# modules read them with the lines entered in the configuration (Configure.ps1, I). A line with
# the name of one read gives its purpose, or a version to show instead; the other lines are only in
# a full report, not in a partial one. A table with nothing to show is ''.
function Get-InventoryTables {
    param(
        [object[]]$Inventory,
        [object[]]$SoftwareLines,
        [object[]]$MachineLines,
        [object]$Latest,
        [switch]$Partial
    )

    $tables = @{ PhysicalSystem = ''; VirtualSystem = ''; Software = '' }
    $tables.PhysicalSystem = Get-PhysicalSystemMarkdown -Inventory $Inventory -MachineLines $MachineLines -Latest $Latest -Partial:$Partial

    $vms = @($Inventory | Where-Object { $_.MoseInventory -eq 'VM' })
    if ($vms.Count -gt 0) {
        $folders = foreach ($folder in @($vms | Group-Object -Property Folder | Sort-Object -Property Name)) {
            $text = "#### $(Format-InventoryCell $folder.Name)`n| PC | Windows Version |`n|----|-----------------|"
            foreach ($vm in @($folder.Group | Sort-Object -Property Name)) {
                $text += "`n| $(Format-InventoryCell $vm.Name) | $(Format-InventoryCell $vm.Os) |"
            }
            $text
        }
        $tables.VirtualSystem = @($folders) -join "`n`n"
    }

    $read = @($Inventory | Where-Object { $_.MoseInventory -eq 'Software' })
    # With the fields a configuration edited by hand may lack.
    $lines = @($SoftwareLines | Where-Object { $_ } | ForEach-Object {
            [pscustomobject]@{ Name = "$(Get-MoseProperty $_ 'Name')"; Version = "$(Get-MoseProperty $_ 'Version')"; Purpose = "$(Get-MoseProperty $_ 'Purpose')" }
        } | Where-Object { $_.Name })
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($item in $read) {
        $line = $lines | Where-Object { $_.Name -eq "$($item.Name)" } | Select-Object -First 1
        $version = if ($line -and $line.Version) { $line.Version } else { "$($item.Version)" }
        $purpose = if ($line -and $line.Purpose) { $line.Purpose } else { "$($item.Purpose)" }
        # Veeam: the mark of the version read, unless the configuration gives another one.
        if ((Get-MoseProperty $item 'Product') -and $version -eq "$($item.Version)") {
            $version = ("$version " + (Get-VersionMark $item $Latest)).Trim()
        }
        $rows.Add([pscustomobject]@{ Name = "$($item.Name)"; Version = $version; Purpose = $purpose })
    }
    if (-not $Partial) {
        foreach ($line in $lines) {
            if (@($read | Where-Object { "$($_.Name)" -eq $line.Name }).Count -eq 0) {
                $rows.Add($line)
            }
        }
    }
    if ($rows.Count -gt 0) {
        $text = "| Name | Version | Purpose |`n|------|---------|---------|"
        # Two Veeam servers of the same version: one line.
        foreach ($group in @($rows | Group-Object -Property Name, Version)) {
            $row = $group.Group[0]
            $text += "`n| $(Format-InventoryCell $row.Name) | $(Format-InventoryCell $row.Version) | $(Format-InventoryCell $row.Purpose) |"
        }
        $tables.Software = $text
    }

    return $tables
}

function Add-ReportSection {
    param(
        [object]$Section,
        [int]$Level
    )

    if (-not (Test-ReportSectionShown $Section)) {
        return
    }
    $title = Get-MoseSectionTitle -Section $Section -Client $config.Client -Date $reportDate
    $report.Add((Format-MoseHeading -Level $Level -Text $title))
    if ($Section.Text) {
        # Written in the layout menu; its own headings, if any, go below the section's.
        $text = Format-MoseTitle $Section.Text @{ Client = $config.Client; Date = $reportDate }
        $report.Add((Set-MarkdownHeadingLevel -Markdown $text -TopLevel ($Level + 1)))
    }
    if ($Section.Table) {
        # Made once every server ran (Get-InventoryTables).
        $report.Add((Set-MarkdownHeadingLevel -Markdown $inventoryTables[$Section.Table] -TopLevel ($Level + 1)))
        return
    }
    foreach ($child in $Section.Children) {
        Add-ReportSection -Section $child -Level ($Level + 1)
    }
    if (-not $Section.Target) {
        return
    }

    # The servers were collected first (Invoke-TargetRuns); a dry run uses sample data.
    try {
        if ($DryRun) {
            $output = @(Get-SampleMarkdown $Section.Target)
        }
        elseif ($Section.Run.Error) {
            $report.Add("Collection failed: $($Section.Run.Error.Exception.Message)")
            return
        }
        else {
            $output = $Section.Run.Lines
        }
        if ($Section.Target.Module -in 'Veeam', 'VeeamApi') {
            $output = @(Add-VeeamLatestLine -Lines @($output) -Latest $latest)
        }
        $content = Set-MarkdownHeadingLevel -Markdown ($output -join [Environment]::NewLine) -TopLevel ($Level + 1) `
            -DropTitle:([bool]$MoseModules[$Section.Target.Module]['DropTitle'])
        if ($content) {
            $report.Add($content)
        }
        else {
            $report.Add('_No report data was returned._')
        }
    }
    catch {
        $report.Add("Collection failed: $($_.Exception.Message)")
        Write-Warning "$($title): $($_.Exception.Message)"
        $script:failedCount++
    }
}

# For -Only: a server matches a word by its module, its module's name or its own name. A plain word
# matches anywhere in them (veeam, sql); * and ? work as in -like.
function Test-TargetMatch {
    param(
        [object]$Target,
        [string[]]$Words
    )

    $label = if ($MoseModules.Contains($Target.Module)) { $MoseModules[$Target.Module].Label } else { '' }
    $names = @($Target.Module, $label, (Get-MoseTargetName $Target))
    foreach ($word in $Words) {
        $pattern = if ($word -match '[*?]') { $word } else { "*$word*" }
        if (@($names | Where-Object { "$_" -like $pattern }).Count -gt 0) {
            return $true
        }
    }
    return $false
}

# The servers of the report: all of them, those -Only names, or those picked from the list
# (-Choose). Label says which in the report, Tag in its file name.
function Select-ReportTargets {
    param(
        [object[]]$Targets
    )

    $words = @($Only | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($Choose) {
        Write-Host ''
        Write-Host "Servers of $($config.Client)" -ForegroundColor Cyan
        for ($i = 0; $i -lt $Targets.Count; $i++) {
            Write-Host ('  {0,2}. {1} {2}' -f ($i + 1), $MoseModules[$Targets[$i].Module].Label, (Get-MoseTargetName $Targets[$i]))
        }
        $answer = "$(Read-Host -Prompt 'Numbers (2,3 or 2-4) or words (veeam, sql), Enter for all')".Trim()
        if ($answer -match '^[\d\s,-]+$') {
            $numbers = foreach ($part in $answer -split ',') {
                if ($part -match '^\s*(\d+)\s*-\s*(\d+)\s*$') {
                    [int]$Matches[1]..[int]$Matches[2]
                }
                elseif ($part -match '^\s*(\d+)\s*$') {
                    [int]$Matches[1]
                }
            }
            $picked = @($numbers | Where-Object { $_ -ge 1 -and $_ -le $Targets.Count } | Sort-Object -Unique | ForEach-Object { $Targets[$_ - 1] })
            $names = @($picked | ForEach-Object { "$($MoseModules[$_.Module].Label) $(Get-MoseTargetName $_)" })
            return [pscustomobject]@{ Targets = $picked; Label = $names -join ', '; Tag = 'part' }
        }
        $words = @($answer -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }
    if ($words.Count -eq 0) {
        return [pscustomobject]@{ Targets = $Targets; Label = ''; Tag = '' }
    }
    $picked = @($Targets | Where-Object { Test-TargetMatch $_ $words })
    $tag = 'part-' + (@($words | ForEach-Object { $_.ToLowerInvariant() -replace '[^a-z0-9.]+', '' } | Where-Object { $_ }) -join '-')
    return [pscustomobject]@{ Targets = $picked; Label = $words -join ', '; Tag = $tag }
}

# A configuration passed by Configure.ps1 is not saved yet, so this script never saves it.
$configFromVault = -not $Config
$originalLocation = Get-Location
$clientFileName = $config.Client -replace '[\\/:*?"<>|\s]', '_'
$debugLogPath = ''
$debugSummary = New-Object System.Collections.Generic.List[string]
if ($DebugLog) {
    $path = Join-Path $PSScriptRoot "$($clientFileName)_Debug_$(Get-Date -Format 'yyyy-MM-dd_HHmmss').log"
    $version = 'unknown'
    $versionPath = Join-Path $PSScriptRoot 'installed-version.txt'
    if (Test-Path -LiteralPath $versionPath) {
        $commit = "$(Get-Content -LiteralPath $versionPath -Raw)".Trim()
        $version = $commit.Substring(0, [math]::Min(7, $commit.Length))
    }
    $header = @(
        "MOSE debug log of the $($config.Client) report, started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        "MOSE version $version, Windows PowerShell $($PSVersionTable.PSVersion) on $env:COMPUTERNAME (Windows $([Environment]::OSVersion.Version)), user $env:USERDOMAIN\$env:USERNAME"
        ''
    )
    try {
        Set-Content -LiteralPath $path -Value $header -Encoding UTF8 -ErrorAction Stop
        $debugLogPath = $path
    }
    catch {
        Write-Warning "The debug log could not be written, the details are only shown here: $($_.Exception.Message)"
    }
}
$failedCount = 0
try {
    # The module scripts expect to run from their own folder.
    Set-Location -LiteralPath $PSScriptRoot

    $reportDate = Get-Date -Format 'yyyy-MM-dd'
    $layout = Get-MoseProperty $config 'Layout'
    # A partial report (-Only, -Choose): only its servers are laid out, the configuration stays whole.
    $selection = Select-ReportTargets -Targets @($config.Targets)
    $reportTargets = [object[]]$selection.Targets
    if ($reportTargets.Count -eq 0) {
        $configured = @($config.Targets | ForEach-Object { "$($MoseModules[$_.Module].Label) $(Get-MoseTargetName $_)" }) -join ', '
        throw "No configured server matches '$($selection.Label)'. The servers: $configured."
    }
    $sections = Get-MoseReportSections -Layout $layout -Targets $reportTargets

    $title = Get-MoseProperty $layout 'Title'
    if (-not $title) {
        $title = $MoseDefaultReportTitle
    }
    $report = New-Object System.Collections.Generic.List[string]
    $report.Add("# $(Format-MoseTitle $title @{ Client = $config.Client; Date = $reportDate })")
    if ($selection.Tag) {
        $report.Add("> Partial report: only $($selection.Label).")
    }
    # What the modules found, for the inventory tables, made once they all ran.
    $inventory = New-Object System.Collections.Generic.List[object]
    $inventoryTables = @{}
    if ($DryRun) {
        $report.Add('> Dry run: sample data, no server was contacted. Only the sections, titles and heading levels are real.')
        foreach ($section in @(Get-TargetSections -Sections $sections)) {
            foreach ($item in @(Get-SampleInventory $section.Target)) {
                $inventory.Add($item)
            }
        }
    }
    else {
        $runs = New-Object System.Collections.Generic.List[object]
        # The lists are passed as they are: @() around one returned by a function fails in Windows
        # PowerShell 5.1 ("Argument types do not match").
        foreach ($section in @(Get-TargetSections -Sections $sections)) {
            $runTitle = Get-MoseSectionTitle -Section $section -Client $config.Client -Date $reportDate
            $run = New-TargetRun -Section $section -Title $runTitle -Index $runs.Count
            $section | Add-Member -NotePropertyName Run -NotePropertyValue $run -Force
            $runs.Add($run)
        }

        # The questions first (TrustedHosts, a login), so none comes while servers are running.
        foreach ($run in $runs) {
            try {
                Confirm-RemotingAccess $run.Target
            }
            catch {
                Write-Warning "Could not check PowerShell remoting to $($run.Target.Server): $($_.Exception.Message)"
            }
        }

        $parallel = if ($ThrottleLimit -gt 1) { ", up to $ThrottleLimit at once" } else { '' }
        Write-Host "Collecting $($runs.Count) server(s)$parallel..." -ForegroundColor DarkGray
        Invoke-TargetRuns -Runs $runs.ToArray()

        # A refused login or an untrusted certificate: offered to fix once every server ended, then
        # that server runs again; twice at most, e.g. a certificate, then the login.
        foreach ($run in $runs) {
            for ($attempt = 1; $attempt -le 2 -and $run.Error; $attempt++) {
                if (-not (Request-RunRetry $run)) {
                    break
                }
                Write-Host "Trying $($run.Title) again..." -ForegroundColor DarkGray
                Write-DebugLog "  $($run.Title) runs again after: $($run.Error.Exception.Message)"
                Invoke-TargetRuns -Runs @($run)
            }
        }

        # The licenses of a Commvault Cloud, from its Subscriptions page exported as CSV, asked for
        # once every server ended.
        foreach ($run in $runs) {
            if (-not $run.Error -and $run.Target.Module -eq 'CommvaultCloud') {
                try {
                    $run.Lines = @(Add-CommvaultSubscriptions $run)
                }
                catch {
                    Write-Warning "The Subscriptions export of $($run.Title) could not be added: $($_.Exception.Message)"
                }
            }
        }

        $failedCount = @($runs | Where-Object { $_.Error }).Count
        if ($DebugLog) {
            foreach ($run in $runs) {
                $debugSummary.Add(('{0,-6} {1,5}  {2}{3}' -f $run.Status, $run.Elapsed, $run.Title, $run.Where))
            }
        }
        foreach ($run in $runs) {
            foreach ($item in $run.Inventory) {
                $inventory.Add($item)
            }
        }
    }
    # The latest ESXi and Windows builds are looked up online only for a real report.
    $latest = Get-LatestVersions -Online:(-not $DryRun) -Inventory $inventory.ToArray()
    $inventoryTables = Get-InventoryTables -Inventory $inventory.ToArray() -Latest $latest -Partial:([bool]$selection.Tag) `
        -SoftwareLines @(Get-MoseProperty $config 'Software' | Where-Object { $_ }) -MachineLines @(Get-MoseProperty $config 'Machines' | Where-Object { $_ })
    foreach ($section in $sections) {
        Add-ReportSection -Section $section -Level 2
    }

    # A partial report gets a name of its own, so the full report of the day stays as it was.
    $suffix = ''
    if ($selection.Tag) {
        $suffix += "_$($selection.Tag)"
    }
    if ($DryRun) {
        $suffix += '_sample'
    }
    $fileName = "$($clientFileName)_Report_$(Get-Date -Format 'yyyy-MM-dd')$suffix.md"
    $outputPath = Join-Path $PSScriptRoot $fileName
    # Any emoji left (a module's, a section text's) as its HTML code, which WordPress's Markdown block needs.
    $reportText = ConvertTo-MoseIconCodes ($report -join ([Environment]::NewLine + [Environment]::NewLine))
    Set-Content -LiteralPath $outputPath -Value $reportText -Encoding UTF8
    $kind = if ($DryRun) { 'sample report (dry run)' } else { 'report' }
    if ($selection.Tag) {
        $kind = "partial $kind"
    }
    Write-Host "$($config.Client) $kind written to $outputPath" -ForegroundColor Green
    if ($failedCount -gt 0 -and -not $DebugLog) {
        Write-Host "$failedCount server(s) failed. To see where, with the call stack: .\Start.ps1 -DebugLog" -ForegroundColor Yellow
    }

    # The RTF copy: when it fails, the Markdown report is still there, so a warning is enough.
    $rtfPath = $null
    if ($OutRTF) {
        try {
            $rtfPath = & (Join-Path $PSScriptRoot 'ConvertTo-Rtf.ps1') -Path $outputPath | Select-Object -Last 1
            Write-Host "RTF copy written to $rtfPath" -ForegroundColor Green
        }
        catch {
            $location = Get-MoseErrorLocation $_
            Write-Warning "The RTF copy failed$(if ($location) { " at $location" }): $($_.Exception.Message). The Markdown report is written. To try again: .\ConvertTo-Rtf.ps1 `"$outputPath`""
        }
    }

    if (-not $NoOpen) {
        Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$outputPath`""
        if ($rtfPath) {
            # The program that opens .rtf files (Word, WordPad, LibreOffice...); none is not an error.
            try {
                Start-Process -FilePath $rtfPath
            }
            catch {
                Write-Host "No program opens .rtf files here; the file is at $rtfPath" -ForegroundColor Yellow
            }
        }
    }

    $reportText
}
catch {
    # The report itself failed, not one of its servers: where it stopped, which the error shown by
    # Start.ps1 doesn't say, and with -DebugLog the statement and the call stack.
    $location = Get-MoseErrorLocation $_
    Write-Host "The report stopped$(if ($location) { " at $location" }): $($_.Exception.Message)" -ForegroundColor Red
    if ($debugLogPath) {
        Write-DebugLog @('', 'The report failed:')
        Write-ErrorDetail $_
    }
    throw
}
finally {
    Set-Location -LiteralPath $originalLocation
    if ($debugSummary.Count -gt 0) {
        $summary = @('', "Summary: $($debugSummary.Count) server(s), $failedCount failed") + @($debugSummary | ForEach-Object { "  $_" })
        $summary | ForEach-Object { Write-Host $_ }
        Write-DebugLog $summary
    }
    if ($debugLogPath) {
        Write-Host "Debug log written to $debugLogPath (it contains the client's server names and addresses)." -ForegroundColor Green
    }
}
