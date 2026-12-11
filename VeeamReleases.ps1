<#
.SYNOPSIS
    What Veeam publishes about Veeam Backup & Replication releases, and the state of Veeam Updater on a Veeam server.

.DESCRIPTION
    Dot-source it: it only defines functions, for Report.ps1, VeeamReport.ps1, VeeamRestReport.ps1 and Update-Veeam.ps1.
    - KB2680 (https://www.veeam.com/kb2680) lists every build with its release date and the KB of its release
      (KB4738 for Veeam 13, KB4696 for 12.3...).
    - That KB names the files of each build (full ISO, patch .exe or .iso) with their SHA-256 (MD5 for older ones).
    - Veeam serves these files at https://download2.veeam.com/VBR/v<major>/<file name>, without a login.
    - Veeam Updater (Veeam 13.1 and later, on Windows) installs updates itself. It has no API: its state is read on
      the Veeam server, from its service, its settings and its logs.
#>

# A page of veeam.com, as text. TLS 1.2 for Windows PowerShell 5.1.
function Get-VeeamWebPage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Uri,
        [int]$TimeoutSec = 30
    )

    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $parameters = @{ Uri = $Uri; UseBasicParsing = $true; TimeoutSec = $TimeoutSec; ErrorAction = 'Stop'; UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) MOSE' }
    return "$((Invoke-WebRequest @parameters).Content)"
}

# The builds of KB2680, newest first as the page lists them: Version ([version], 13.2.0.193), Name (Veeam Backup
# & Replication 13.2), Major, Date, Kb (kb4738, of the row or else of its group) and Appliance (the build of
# the Veeam Software Appliance only, not for Windows). Builds of Veeam 11 and older patches carry a suffix
# (12.0.0.1420 P20230718): it stays in Name.
function ConvertFrom-VeeamBuildList {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Html
    )

    $groupKb = ''
    foreach ($row in [regex]::Matches($Html, '(?s)<tr[^>]*>(.*?)</tr>')) {
        $cells = @([regex]::Matches($row.Groups[1].Value, '(?s)<td[^>]*>(.*?)</td>') | ForEach-Object { $_.Groups[1].Value })
        $kbLink = [regex]::Match($row.Groups[1].Value, '(?i)veeam\.com/(kb\d{4})\b')
        # A group's heading (Veeam Backup & Replication 13 Releases) spans the row; some link the group's KB.
        if ($cells.Count -eq 1) {
            $groupKb = if ($kbLink.Success) { $kbLink.Groups[1].Value.ToLowerInvariant() } else { '' }
            continue
        }
        if ($cells.Count -lt 3) {
            continue
        }
        $text = @($cells | ForEach-Object { (($_ -replace '<[^>]+>', ' ') -replace '&amp;', '&' -replace '&nbsp;|\xA0', ' ' -replace '\s+', ' ').Trim() })
        $build = $null
        $buildCell = @($text | Where-Object { $_ -match '^(\d+\.\d+\.\d+\.\d+)\b' } | Select-Object -First 1)
        if (-not $buildCell -or -not [version]::TryParse(([regex]::Match($buildCell[0], '^\d+\.\d+\.\d+\.\d+')).Value, [ref]$build)) {
            continue
        }
        $date = $null
        $dateCell = @($text | Where-Object { $_ -match '^\d{4}-\d{2}-\d{2}$' } | Select-Object -First 1)
        if ($dateCell) {
            $date = [datetime]::ParseExact($dateCell[0], 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        }
        $kb = if ($kbLink.Success) { $kbLink.Groups[1].Value.ToLowerInvariant() } else { $groupKb }
        [pscustomobject]@{
            Version   = $build
            Name      = $text[0]
            Major     = $build.Major
            Date      = $date
            Kb        = $kb
            Appliance = "$($row.Groups[1].Value)" -match '(?i)Software Appliance'
        }
    }
}

# The builds of KB2680, read online.
function Get-VeeamBuildList {
    param(
        [int]$TimeoutSec = 30
    )

    $url = 'https://www.veeam.com/kb2680'
    $builds = @(ConvertFrom-VeeamBuildList -Html (Get-VeeamWebPage -Uri $url -TimeoutSec $TimeoutSec))
    if ($builds.Count -eq 0) {
        throw "No Veeam build was found in $($url): the page may have changed."
    }
    return $builds
}

# The newest Windows build of each major version (12, 13...), by version: a later fix of an older line (13.0.3,
# August) is not the newest of 13 when 13.1.1 is out. A hashtable: "13" = the build (see ConvertFrom-VeeamBuildList).
function Get-VeeamLatestBuilds {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Builds
    )

    $latest = @{}
    foreach ($build in @($Builds | Where-Object { -not $_.Appliance })) {
        $key = "$($build.Major)"
        if (-not $latest.ContainsKey($key) -or $build.Version -gt $latest[$key].Version) {
            $latest[$key] = $build
        }
    }
    return $latest
}

# The files a release KB names: FileName, Version, Released (the date in the name: a build repacked later keeps its
# version with a newer date), Kind (Iso: the full installation; PatchExe and PatchIso: a patch for an older build of
# the same line, 12.3.2.x; UpdateIso), HashAlgorithm (SHA256, else SHA1 or MD5), Hash and Url.
function ConvertFrom-VeeamReleaseFiles {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Html
    )

    $pattern = 'VeeamBackup(?:&amp;|&)Replication_(\d+\.\d+\.\d+\.\d+)_(\d{8})(_patch|_update)?\.(iso|exe)'
    $names = @([regex]::Matches($Html, $pattern))
    $seen = @{}
    for ($i = 0; $i -lt $names.Count; $i++) {
        $match = $names[$i]
        $fileName = $match.Value -replace '&amp;', '&'
        if ($seen.ContainsKey($fileName)) {
            continue
        }
        # The hash follows the name, before the next file's name.
        $end = $Html.Length
        for ($j = $i + 1; $j -lt $names.Count; $j++) {
            if (($names[$j].Value -replace '&amp;', '&') -ne $fileName) {
                $end = $names[$j].Index
                break
            }
        }
        $after = $Html.Substring($match.Index, [Math]::Min($end, $match.Index + 1500) - $match.Index)
        $hash = [regex]::Match($after, '(?i)\b(SHA-?256|SHA-?1|MD5)\b\s*:?\s*(?:<[^>]+>\s*)*([0-9A-F]{64}|[0-9A-F]{40}|[0-9A-F]{32})\b')
        if (-not $hash.Success) {
            continue
        }
        $seen[$fileName] = $true
        $version = [version]$match.Groups[1].Value
        $kind = switch ("$($match.Groups[3].Value)$($match.Groups[4].Value)".ToLowerInvariant()) {
            'iso' { 'Iso' }
            '_patchexe' { 'PatchExe' }
            '_patchiso' { 'PatchIso' }
            '_updateiso' { 'UpdateIso' }
            default { 'Other' }
        }
        [pscustomobject]@{
            FileName      = $fileName
            Version       = $version
            Released      = [datetime]::ParseExact($match.Groups[2].Value, 'yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture)
            Kind          = $kind
            HashAlgorithm = ($hash.Groups[1].Value.ToUpperInvariant() -replace '-', '')
            Hash          = $hash.Groups[2].Value.ToUpperInvariant()
            Url           = Get-VeeamDownloadUrl -FileName $fileName
        }
    }
}

# The files of a release KB (kb4738), read online.
function Get-VeeamReleaseFiles {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Kb,
        [int]$TimeoutSec = 30
    )

    $url = "https://www.veeam.com/$($Kb.ToLowerInvariant())"
    $files = @(ConvertFrom-VeeamReleaseFiles -Html (Get-VeeamWebPage -Uri $url -TimeoutSec $TimeoutSec))
    if ($files.Count -eq 0) {
        throw "No Veeam file with its hash was found in $($url): the page may have changed."
    }
    return $files
}

# Where Veeam serves a file of its KBs.
function Get-VeeamDownloadUrl {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    if ($FileName -notmatch '_(\d+)\.\d+\.\d+\.\d+_') {
        throw "Not a Veeam Backup & Replication file name: $FileName"
    }
    return "https://download2.veeam.com/VBR/v$($Matches[1])/$FileName"
}

# The file that takes a server from $Installed to $Target: the patch .exe when both are on the same line (12.3.2.x,
# a patch only applies to its line), else the full ISO; of a build repacked later, the newest. $null when the KB
# names none.
function Select-VeeamFile {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Files,
        [Parameter(Mandatory = $true)]
        [version]$Target,
        [version]$Installed,
        [switch]$FullIso
    )

    $ofTarget = @($Files | Where-Object { $_.Version -eq $Target } | Sort-Object -Property Released -Descending)
    $sameLine = $Installed -and $Installed.Major -eq $Target.Major -and $Installed.Minor -eq $Target.Minor -and $Installed.Build -eq $Target.Build
    if ($sameLine -and -not $FullIso) {
        $patch = $ofTarget | Where-Object { $_.Kind -eq 'PatchExe' } | Select-Object -First 1
        if ($patch) {
            return $patch
        }
    }
    return $ofTarget | Where-Object { $_.Kind -eq 'Iso' } | Select-Object -First 1
}

# The state of Veeam Updater on this computer, a Veeam server: Installed, Service (its status), StartMode,
# Automatic ($true/$false when its settings say, else $null), LastActivity (its newest log), Packages (the update
# packages it keeps), BackupServiceAccount (Veeam Updater does not work when the Veeam Backup Service runs under
# another account than LocalSystem) and Error. Self-contained: it also runs on a remote server, sent as
# ${function:Get-VeeamUpdaterState}.
function Get-VeeamUpdaterState {
    $state = [pscustomobject]@{ Installed = $false; Service = ''; StartMode = ''; Automatic = $null; LastActivity = $null; Packages = @(); BackupServiceAccount = ''; Error = '' }
    try {
        $services = @(Get-CimInstance -ClassName Win32_Service -ErrorAction Stop)
        $updater = $services | Where-Object { $_.Name -like '*VeeamUpdater*' -or $_.DisplayName -like '*Veeam*Updater*' } | Select-Object -First 1
        $backup = $services | Where-Object { $_.Name -eq 'VeeamBackupSvc' } | Select-Object -First 1
        if ($backup) {
            $state.BackupServiceAccount = "$($backup.StartName)"
        }
        $root = Join-Path $env:ProgramData 'Veeam\Updater'
        $state.Installed = [bool]$updater -or (Test-Path -LiteralPath $root)
        if ($updater) {
            $state.Service = "$($updater.State)"
            $state.StartMode = "$($updater.StartMode)"
        }
        $logs = Join-Path $root 'Logs'
        if (Test-Path -LiteralPath $logs) {
            $newest = Get-ChildItem -LiteralPath $logs -File -Recurse -ErrorAction SilentlyContinue | Sort-Object -Property LastWriteTime -Descending | Select-Object -First 1
            if ($newest) {
                $state.LastActivity = $newest.LastWriteTime
            }
        }
        $packages = Join-Path $root 'Data\Cache\packages'
        if (Test-Path -LiteralPath $packages) {
            $state.Packages = @(Get-ChildItem -LiteralPath $packages -ErrorAction SilentlyContinue | Sort-Object -Property LastWriteTime -Descending | ForEach-Object { $_.Name })
        }
        # Its settings, when they are in a file: the switch for the automatic installation of updates.
        foreach ($file in @(Get-ChildItem -LiteralPath $root -Filter 'appsettings*.json' -File -ErrorAction SilentlyContinue)) {
            $text = Get-Content -LiteralPath $file.FullName -Raw -ErrorAction SilentlyContinue
            $switch = [regex]::Match("$text", '(?i)"(EnableForSecurityUpdates|EnableAutomaticUpdates|AutomaticUpdatesEnabled|AutoUpdateEnabled)"\s*:\s*(true|false)')
            if ($switch.Success) {
                $state.Automatic = $switch.Groups[2].Value -eq 'true'
                break
            }
        }
    }
    catch {
        $state.Error = $_.Exception.Message
    }
    return $state
}

# The build of Veeam Backup & Replication installed on this computer (13.2.0.193): of the server, else of the
# console, $null when neither is. The version of its programs, which every patch updates, or else of its entry in
# Programs and Features. VeeamReport.ps1 has a copy, as it also runs alone on the Veeam server.
function Get-VeeamInstalledBuild {
    $parse = {
        param([string]$Text)
        $match = [regex]::Match("$Text", '^\s*(\d+\.\d+\.\d+\.\d+)')
        if ($match.Success) { [version]$match.Groups[1].Value }
    }
    $core = "$((Get-ItemProperty -Path 'HKLM:\SOFTWARE\Veeam\Veeam Backup and Replication' -Name 'CorePath' -ErrorAction SilentlyContinue).CorePath)"
    $folder = Join-Path $env:ProgramFiles 'Veeam\Backup and Replication'
    $entries = @(Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { "$($_.DisplayName)" -match '^Veeam Backup (&|and) Replication (Server|Console)\b' })
    $roles = [ordered]@{
        Server  = @($(if ($core) { Join-Path $core 'Veeam.Backup.Service.exe' }), (Join-Path $folder 'Backup\Veeam.Backup.Service.exe'))
        Console = @((Join-Path $folder 'Console\Veeam.Backup.Shell.exe'))
    }
    foreach ($role in $roles.Keys) {
        $found = @()
        foreach ($path in @($roles[$role] | Where-Object { $_ })) {
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                $found += & $parse (Get-Item -LiteralPath $path).VersionInfo.ProductVersion
                $found += & $parse (Get-Item -LiteralPath $path).VersionInfo.FileVersion
            }
        }
        foreach ($entry in @($entries | Where-Object { "$($_.DisplayName)" -match $role })) {
            $found += & $parse $entry.DisplayVersion
        }
        $newest = @($found | Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1)
        if ($newest) {
            return "$($newest[0])"
        }
    }
    return $null
}

# Veeam Updater comes with Veeam 13.1.
function Test-VeeamUpdaterVersion {
    param(
        [string]$Version
    )

    $installed = $null
    return [version]::TryParse(([regex]::Match("$Version", '^\d+\.\d+(\.\d+){0,2}')).Value, [ref]$installed) -and $installed -ge [version]'13.1'
}

# Get-VeeamUpdaterState on the Veeam server $Server: here when it is this computer, else over PowerShell remoting.
function Read-VeeamUpdaterState {
    param(
        [string]$Server = 'localhost',
        [pscredential]$Credential,
        [System.Management.Automation.Runspaces.PSSession]$Session,
        [switch]$ThisComputer
    )

    if ($ThisComputer) {
        return Get-VeeamUpdaterState
    }
    $command = ${function:Get-VeeamUpdaterState}
    if ($Session) {
        return Invoke-Command -Session $Session -ScriptBlock $command -ErrorAction Stop
    }
    $parameters = @{ ComputerName = $Server; ScriptBlock = $command; ErrorAction = 'Stop'; SessionOption = (New-PSSessionOption -OpenTimeout 20000 -OperationTimeout 60000) }
    if ($Credential) {
        $parameters.Credential = $Credential
    }
    return Invoke-Command @parameters
}

# The report's line for Veeam Updater of a Veeam server of version $Version: read (Read-VeeamUpdaterState), then
# written (Format-VeeamUpdaterLine). Older versions than 13.1 have no Veeam Updater, and no line ('').
function Get-VeeamUpdaterLine {
    param(
        [string]$Version,
        [string]$Server = 'localhost',
        [pscredential]$Credential,
        [System.Management.Automation.Runspaces.PSSession]$Session,
        [switch]$ThisComputer
    )

    if (-not (Test-VeeamUpdaterVersion $Version)) {
        return ''
    }
    try {
        $state = Read-VeeamUpdaterState -Server $Server -Credential $Credential -Session $Session -ThisComputer:$ThisComputer
        return Format-VeeamUpdaterLine -State $state
    }
    catch {
        # WinRM's messages run over several lines and sentences: its first sentence.
        $message = (("$($_.Exception.Message)" -split '\r?\n' | Where-Object { $_.Trim() } | Select-Object -First 1) -replace '\s+', ' ').Trim()
        $message = $message -replace '^Connecting to remote server \S+ failed with the following error message\s*:\s*', ''
        $message = ($message -split '(?<=\.)\s+', 2)[0]
        if ($message.Length -gt 200) {
            $message = $message.Substring(0, 200) + '...'
        }
        if (-not $ThisComputer -and -not $Session) {
            $message = "PowerShell remoting to $Server failed: $message"
        }
        return Format-VeeamUpdaterLine -NotRead $message
    }
}

# The report's line for Veeam Updater, from Get-VeeamUpdaterState, or why it was not read.
function Format-VeeamUpdaterLine {
    param(
        [object]$State,
        [string]$NotRead
    )

    if ($NotRead) {
        return "- :question: Veeam Updater: not read ($NotRead)`n"
    }
    if ($State.Error) {
        return "- :question: Veeam Updater: not read ($($State.Error))`n"
    }
    if (-not $State.Installed) {
        return "- :warning: Veeam Updater: not found on the Veeam server, so it installs no update`n"
    }
    $parts = New-Object System.Collections.Generic.List[string]
    $ok = $true
    if ($State.Service) {
        $parts.Add("service $($State.Service.ToLowerInvariant())")
        if ($State.Service -ne 'Running') {
            $ok = $false
        }
    }
    else {
        $parts.Add('no service')
        $ok = $false
    }
    if ($State.Automatic -is [bool]) {
        $parts.Add($(if ($State.Automatic) { 'installs updates automatically' } else { 'automatic installation off' }))
    }
    if ($State.LastActivity) {
        $days = [int][Math]::Floor(((Get-Date) - [datetime]$State.LastActivity).TotalDays)
        $parts.Add("last activity $(([datetime]$State.LastActivity).ToString('yyyy-MM-dd HH:mm'))")
        # It checks for updates every 12 hours.
        if ($days -ge 3) {
            $ok = $false
        }
    }
    $account = "$($State.BackupServiceAccount)"
    if ($account -and $account -notmatch '(?i)^(LocalSystem|NT AUTHORITY\\SYSTEM|\.\\LocalSystem)$') {
        $parts.Add("the Veeam Backup Service runs as $account, which Veeam Updater does not support")
        $ok = $false
    }
    $mark = if ($ok) { ':white_check_mark:' } else { ':warning:' }
    return "- $mark Veeam Updater: $($parts -join ', ')`n"
}

# $Body, a Veeam report, with $Line after its "- Veeam version: ..." line.
function Add-VeeamVersionNote {
    param(
        [string]$Body,
        [string]$Line
    )

    $match = [regex]::Match("$Body", '(?m)^- Veeam version: [^\n]*\n')
    if (-not $Line -or -not $match.Success) {
        return $Body
    }
    return $Body.Insert($match.Index + $match.Length, $Line)
}
