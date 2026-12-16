<#
.SYNOPSIS
    Checks the antivirus exclusions Commvault needs on a Commvault server (CommServe, MediaAgent or client), from
    Commvault's "Antivirus Exclusions for Windows", and adds the missing ones to Microsoft Defender.

.DESCRIPTION
    Run it as an administrator on a server with Commvault software.
    1. Commvault here: its roles (CommServe, MediaAgent, client, from its services), its version, its install
       folder and the folders it uses, read from its registry (Index Cache, Job Results, Updates Cache, DR backups,
       Web Server cache) and, on a MediaAgent, the disk libraries (CV_MAGNETIC) and deduplication databases
       (CV_SIDB) of its local disks, up to 4 folders deep.
    2. The exclusions Commvault lists for them: the folders, and its programs as one process exclusion,
       <install>\Base\*: every program there, by its full path. Commvault lists them by name (cvd.exe, setup.exe,
       curl.exe...), and a name excludes a program of that name anywhere on the computer. The folders Commvault
       lists by file extension (Index Cache, CV_MAGNETIC, CV_SIDB) are excluded whole: Microsoft Defender can't
       limit an extension to a folder and the folders in it.
    3. The antivirus: Microsoft Defender (active or passive, its exclusions, a policy that ignores the ones set on
       the computer) and the other security software running (ESET, Sophos, SentinelOne...).
    4. Each exclusion needed: present in Microsoft Defender or missing; after a confirmation, the missing ones are
       added (Add-MpPreference), then read again.
    Other security software is set in its own console: the list for it is saved in
    C:\ProgramData\MOSE\Commvault-AvExclusions\<computer>.txt, with a transcript of each run.
    Commvault warns that exclusions widen what malware can reach, and that no scheduled or on-demand scan should
    run during backups.
    Exit code 0 when every exclusion needed is in Microsoft Defender at the end (or Defender is not used), 1 when
    some are missing or a server could not be read.

.PARAMETER ComputerName
    Other Commvault servers (MediaAgents, clients...) to check and set too, over PowerShell remoting (WinRM): each
    one is read where it runs.

.PARAMETER Credential
    The account for -ComputerName (default: the account running this).

.PARAMETER ExtraPath
    Other folders to exclude on this computer: a disk library or deduplication database not found (deeper than 4
    folders), a DR backup folder elsewhere, the Solr or CI index folder of Content Indexing, the replication log
    folder of ContinuousDataReplicator, the Temp folder of the SharePoint agent's service account...

.PARAMETER AnalyzeOnly
    Only the check: nothing is added.

.PARAMETER Silent
    Asks nothing: adds the missing exclusions to Microsoft Defender wherever it applies the exclusions set on the
    computer. For the Script Manager's Silent tick box, a remote session or a scheduled task.

.NOTES
    Run as Administrator. Commvault: https://documentation.commvault.com/v11/software/antivirus_exclusions_for_windows.html
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName,

    [pscredential]$Credential,

    [string[]]$ExtraPath,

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

# The first sentence of an error, without the prefix of WinRM.
function Get-ShortError([string]$Message) {
    $text = ("$Message" -replace '^\[[^\]]+\]\s*', '' -replace '^Connecting to remote server \S+ failed with the following error message\s*:\s*', '').Trim()
    $first = [regex]::Match($text, '^.*?[.!?](?=\s|$)')
    if ($first.Success) { return $first.Value }
    return $text
}

# What a computer needs (Commvault's list) and what Microsoft Defender has there. Self-contained, so that it also
# runs on other servers (Invoke-Command). $Folders: @{ Path; Reason } to exclude too (-ExtraPath).
function Get-CommvaultAvExclusionState {
    param(
        [object[]]$Folders
    )

    $pf = if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }
    $pf86 = if (${env:ProgramFiles(x86)}) { ${env:ProgramFiles(x86)} } else { $pf }
    $pd = $env:ProgramData
    $win = $env:windir

    # A path as Defender compares it: variables expanded, lower case, no final \ (but C:\).
    function ConvertTo-Key([string]$Path) {
        $key = [Environment]::ExpandEnvironmentVariables("$Path").Trim().ToLowerInvariant()
        if ($key -match '^[a-z]:\\?$') { return $key.Substring(0, 2) + '\' }
        return $key.TrimEnd('\')
    }

    # Whether one of $By excludes the folder $Path: the same, a folder above it, or a pattern (*) matching it or a
    # folder above.
    function Test-Covered([string]$Path, [string[]]$By) {
        $key = ConvertTo-Key $Path
        foreach ($entry in @($By | Where-Object { $_ })) {
            $other = ConvertTo-Key $entry
            if ($other -eq $key) { return $true }
            $prefix = if ($other.EndsWith('\')) { $other } else { "$other\" }
            if ($key.StartsWith($prefix)) { return $true }
            if ($other -match '[*?]') {
                $escaped = [System.Management.Automation.WildcardPattern]::Escape($other) -replace '`\*', '*' -replace '`\?', '?'
                $pattern = New-Object System.Management.Automation.WildcardPattern($escaped, [System.Management.Automation.WildcardOptions]::IgnoreCase)
                $current = $key
                while ($current) {
                    if ($pattern.IsMatch($current)) { return $true }
                    $cut = $current.LastIndexOf('\')
                    if ($cut -lt 3) { break }
                    $current = $current.Substring(0, $cut)
                }
            }
        }
        return $false
    }

    # Whether one of $By excludes the processes $Path stands for (C:\...\Base\*): the same entry, or one whose each
    # folder matches. A * at the end covers the programs of that folder only, not of the folders in it.
    function Test-ProcessCovered([string]$Path, [string[]]$By) {
        $parts = @((ConvertTo-Key $Path) -split '\\')
        foreach ($entry in @($By | Where-Object { $_ })) {
            $other = @((ConvertTo-Key $entry) -split '\\')
            if ($other.Count -ne $parts.Count) { continue }
            $all = $true
            for ($i = 0; $i -lt $parts.Count; $i++) {
                if ($other[$i] -eq $parts[$i]) { continue }
                $escaped = [System.Management.Automation.WildcardPattern]::Escape($other[$i]) -replace '`\*', '*' -replace '`\?', '?'
                if (-not (New-Object System.Management.Automation.WildcardPattern($escaped, [System.Management.Automation.WildcardOptions]::IgnoreCase)).IsMatch($parts[$i])) { $all = $false; break }
            }
            if ($all) { return $true }
        }
        return $false
    }

    $needed = New-Object System.Collections.Generic.List[object]
    $notes = New-Object System.Collections.Generic.List[string]
    function Add-Needed([string]$Path, [string]$Reason, [string]$Kind = 'Folder') {
        $Path = "$Path".Trim()
        if (-not $Path) { return }
        if ($Path -match '^[A-Za-z]:\\?$') { $Path = $Path.Substring(0, 2) + '\' }
        elseif ($Kind -eq 'Folder') { $Path = $Path.TrimEnd('\') }
        $key = ConvertTo-Key $Path
        foreach ($item in $needed) {
            if ($item.Kind -eq $Kind -and (ConvertTo-Key $item.Path) -eq $key) { return }
        }
        $needed.Add([pscustomobject]@{ Path = $Path; Reason = $Reason; Kind = $Kind; Present = $null })
    }

    # Folders named so on the local disks (mount points included), up to $Depth folders deep, without looking
    # into Windows, the program folders or the users' ones, nor into a folder found.
    function Find-NamedFolder([string[]]$Names, [int]$Depth = 4, [int]$Limit = 20000) {
        $found = New-Object System.Collections.Generic.List[string]
        $skip = @('Windows', 'Program Files', 'Program Files (x86)', 'ProgramData', 'Users', '$Recycle.Bin', 'System Volume Information', 'Recovery', 'PerfLogs', 'Config.Msi')
        $roots = @(Get-CimInstance -ClassName Win32_Volume -Filter 'DriveType = 3' -ErrorAction SilentlyContinue |
            Where-Object { "$($_.Name)" -match '^[A-Za-z]:\\' } | ForEach-Object { "$($_.Name)" })
        if (-not $roots.Count) {
            $roots = @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | Where-Object { "$($_.Root)" -match '^[A-Za-z]:\\$' } | ForEach-Object { "$($_.Root)" })
        }
        $queue = New-Object System.Collections.Queue
        foreach ($root in $roots) { $queue.Enqueue(@($root, 0)) }
        $seen = 0
        while ($queue.Count -gt 0 -and $seen -lt $Limit) {
            $entry = $queue.Dequeue()
            foreach ($dir in @(Get-ChildItem -LiteralPath $entry[0] -Directory -Force -ErrorAction SilentlyContinue)) {
                $seen++
                if ($Names -contains $dir.Name) { $found.Add($dir.FullName); continue }
                if ($entry[1] + 1 -ge $Depth) { continue }
                if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($entry[1] -eq 0 -and $skip -contains $dir.Name) { continue }
                $queue.Enqueue(@($dir.FullName, ($entry[1] + 1)))
            }
        }
        return [pscustomobject]@{ Folders = @($found); Complete = ($queue.Count -eq 0) }
    }

    # ---- Commvault installed here ----
    $products = @(Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { "$($_.DisplayName)" -match '^Commvault' } |
        ForEach-Object { [pscustomobject]@{ Name = "$($_.DisplayName)".Trim(); Version = "$($_.DisplayVersion)".Trim(); Location = "$($_.InstallLocation)".Trim() } } |
        Sort-Object -Property Name, Version -Unique)
    $services = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^Gx' -or "$($_.DisplayName)" -match '^Commvault' })
    function Test-CommvaultService([string]$Name, [string]$Display) {
        return [bool]@($services | Where-Object { $_.Name -match $Name -or "$($_.DisplayName)" -match $Display }).Count
    }
    $isCommServe = Test-CommvaultService '^(GxJobMgr|GxClMgrS)\(' '^Commvault (Job Manager|Client Manager Service)'
    $isMediaAgent = Test-CommvaultService '^GxMMM\(' '^Commvault Media Mount Manager'
    $isClient = Test-CommvaultService '^GxCVD\(' '^Commvault Communications Service'

    # Every folder Commvault names in its registry (its instances, and two levels of keys in them), by value.
    $registry = New-Object System.Collections.Generic.List[object]
    $keys = @()
    foreach ($galaxy in 'HKLM:\SOFTWARE\CommVault Systems\Galaxy', 'HKLM:\SOFTWARE\Commvault\Galaxy') {
        foreach ($instance in @(Get-ChildItem -LiteralPath $galaxy -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like 'Instance*' })) {
            $keys += $instance
            foreach ($child in @(Get-ChildItem -LiteralPath $instance.PSPath -ErrorAction SilentlyContinue)) {
                $keys += $child
                $keys += @(Get-ChildItem -LiteralPath $child.PSPath -ErrorAction SilentlyContinue)
            }
        }
    }
    foreach ($key in $keys) {
        $properties = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
        if (-not $properties) { continue }
        foreach ($property in $properties.PSObject.Properties) {
            if ($property.Name -like 'PS*' -or $property.Value -isnot [string]) { continue }
            $value = [Environment]::ExpandEnvironmentVariables("$($property.Value)").Trim().TrimEnd('\')
            if ($value -match '^[A-Za-z]:\\' -and (Test-Path -LiteralPath $value -PathType Container)) {
                $registry.Add([pscustomobject]@{ Key = $key.PSChildName; Name = $property.Name; Path = $value })
            }
        }
    }

    $cvHome = @($registry | Where-Object { $_.Name -match 'GALAXYHOME$' } | ForEach-Object { $_.Path }) | Select-Object -First 1
    if (-not $cvHome) {
        $cvHome = @($products | Where-Object { $_.Location -and (Test-Path -LiteralPath $_.Location -PathType Container) } | ForEach-Object { $_.Location.TrimEnd('\') }) | Select-Object -First 1
    }
    if (-not $cvHome -and (Test-Path -LiteralPath "$pf\Commvault\ContentStore" -PathType Container)) { $cvHome = "$pf\Commvault\ContentStore" }
    # Commvault's list names its install path, software_installation_path\Commvault: the folder above ContentStore.
    $root = ''
    if ($cvHome) {
        $parent = Split-Path -Parent $cvHome
        $root = if ($parent -and (Split-Path -Leaf $parent) -eq 'Commvault') { $parent } else { $cvHome }
    }
    elseif (Test-Path -LiteralPath "$pf\Commvault" -PathType Container) { $root = "$pf\Commvault" }

    $isCommvault = $products.Count -gt 0 -or $isCommServe -or $isMediaAgent -or $isClient -or [bool]$root
    $role = @()
    if ($isCommServe) { $role += 'CommServe' }
    if ($isMediaAgent) { $role += 'MediaAgent' }
    if (-not $role -and $isCommvault) { $role += 'client' }
    $version = ''
    foreach ($product in $products) {
        if ($product.Version -match '^\d+\.\d+' -and ([version]($Matches[0] + '.0')) -gt [version](("$version" -replace '^$', '0.0') + '.0')) { $version = $Matches[0] }
    }

    $libraries = $null
    if ($isCommvault) {
        # ---- Commvault's list ----
        if ($root) { Add-Needed $root 'Commvault software (its install folder: Index Cache, Job Results, Updates Cache and logs in it by default)' }
        if (Test-Path -LiteralPath "$pd\Commvault Systems" -PathType Container) { Add-Needed "$pd\Commvault Systems" 'Commvault software' }
        foreach ($entry in $registry) {
            $what = switch -Regex ($entry.Name) {
                'INDEXCACHE|IDXCACHE' { 'Index Cache'; break }
                'JOBRESULT' { 'Job Results folder'; break }
                'SOFTWARECACHE|UPDATECACHE|CVPACKAGES|CVUPDATES' { 'Updates Cache (SoftwareCache)'; break }
                'CACHEDATAFILESPATH' { 'Web Server cache of Content Indexing and Search'; break }
                default { '' }
            }
            if (-not $what) {
                if ($entry.Path -match '\\SoftwareCache$') { $what = 'Updates Cache (SoftwareCache)' }
                elseif ($entry.Path -match '\\(CommserveDR|CS_DR)$') { $what = 'DR backups of the CommServe' }
            }
            if ($what) { Add-Needed $entry.Path "$what (registry $($entry.Key)\$($entry.Name))" }
        }
        foreach ($folder in @(Get-Item -Path "$win\Microsoft.NET\Framework64\*\Temporary ASP.NET Files\dm2websvc" -ErrorAction SilentlyContinue)) {
            Add-Needed $folder.FullName 'Commvault web service (dm2websvc)'
        }
        if (Test-Path -LiteralPath "$win\Temp\vmware-SYSTEM" -PathType Container) { Add-Needed "$win\Temp\vmware-SYSTEM" 'Virtual Server Agent (VMware VDDK)' }
        foreach ($path in "$pf\CVArchiverAddin", "$pf86\CVArchiverAddin") {
            if (Test-Path -LiteralPath $path -PathType Container) { Add-Needed $path 'Outlook add-in (ContentStore Email Viewer)' }
        }

        if ($isMediaAgent) {
            $libraries = Find-NamedFolder -Names 'CV_MAGNETIC', 'CV_SIDB'
            foreach ($path in $libraries.Folders) {
                $what = if ((Split-Path -Leaf $path) -eq 'CV_SIDB') { 'deduplication database (CV_SIDB)' } else { 'disk library (CV_MAGNETIC)' }
                Add-Needed $path "MediaAgent, $what"
            }
            if (-not $libraries.Folders.Count) { $notes.Add('MediaAgent: no disk library (CV_MAGNETIC) or deduplication database (CV_SIDB) found on the local disks, up to 4 folders deep: give their folders with -ExtraPath when this MediaAgent has some.') }
            elseif (-not $libraries.Complete) { $notes.Add('MediaAgent: the search for disk libraries and deduplication databases stopped after 20000 folders: give any other with -ExtraPath.') }
            $notes.Add('MediaAgent: a disk library on a network path (UNC) is to exclude too where an antivirus scans network files (Microsoft Defender does not, by default).')
        }
        if ($isCommServe -and -not @($needed | Where-Object { $_.Reason -like 'DR backups*' }).Count) {
            $notes.Add("CommServe: the DR backup folder set in the CommCell (DR Backup settings) is excluded with the install folder when it is in it; elsewhere, give it with -ExtraPath.")
        }

        # The programs, by their folder (Commvault Executables), and the CommCell Console's Java when it is here.
        if ($cvHome -and (Test-Path -LiteralPath "$cvHome\Base" -PathType Container)) {
            Add-Needed "$cvHome\Base\*" 'Commvault programs: the files they open (Commvault Executables)' 'Process'
        }
        foreach ($folder in "$cvHome\jre\bin", "$cvHome\GUI\jre\bin", "$root\jre\bin") {
            if ($cvHome -and (Test-Path -LiteralPath "$folder\java.exe" -PathType Leaf)) {
                Add-Needed "$folder\*" 'CommCell Console (java.exe, javaw.exe)' 'Process'
                break
            }
        }

        foreach ($folder in @($Folders | Where-Object { $_ })) {
            if ("$($folder.Path)" -match '^[A-Za-z]:\\') { Add-Needed "$($folder.Path)" "$($folder.Reason)" }
        }
        $notes.Add('Commvault: no scheduled or on-demand antivirus scan should run during backups, and a host intrusion prevention system (HIPS) can slow or fail them too.')
    }

    # A folder inside another one needed is excluded with it.
    $final = @()
    for ($i = 0; $i -lt $needed.Count; $i++) {
        if ($needed[$i].Kind -ne 'Folder') { $final += $needed[$i]; continue }
        $others = @(for ($j = 0; $j -lt $needed.Count; $j++) { if ($j -ne $i -and $needed[$j].Kind -eq 'Folder') { $needed[$j].Path } })
        if (-not (Test-Covered $needed[$i].Path $others)) { $final += $needed[$i] }
    }

    # ---- Microsoft Defender ----
    $defender = [ordered]@{ Installed = $false; Running = $false; Mode = ''; RealTime = $null; Tamper = $null; Readable = $false; LocalIgnored = $false; Paths = @(); Processes = @(); Error = '' }
    $service = Get-Service -Name 'WinDefend' -ErrorAction SilentlyContinue
    if ($service -and (Get-Command -Name 'Get-MpPreference' -ErrorAction SilentlyContinue)) {
        $defender.Installed = $true
        $defender.Running = "$($service.Status)" -eq 'Running'
        if ($defender.Running) {
            try {
                $status = Get-MpComputerStatus -ErrorAction Stop
                if ($status.PSObject.Properties['AMRunningMode']) { $defender.Mode = "$($status.AMRunningMode)" }
                $defender.RealTime = [bool]$status.RealTimeProtectionEnabled
                if ($status.PSObject.Properties['IsTamperProtected']) { $defender.Tamper = [bool]$status.IsTamperProtected }
            }
            catch { $defender.Error = $_.Exception.Message }
            try {
                $preference = Get-MpPreference -ErrorAction Stop
                $paths = @($preference.ExclusionPath | Where-Object { $_ } | ForEach-Object { "$_" })
                $processes = @($preference.ExclusionProcess | Where-Object { $_ } | ForEach-Object { "$_" })
                # HideExclusionsFromLocalAdmins: "N/A: Must be an administrator to view exclusions".
                if (@($paths + $processes | Where-Object { $_ -match '^N/A' }).Count) { $paths = @(); $processes = @() }
                else { $defender.Readable = $true }
                $defender.Paths = $paths
                $defender.Processes = $processes
            }
            catch { $defender.Error = $_.Exception.Message }
        }
        foreach ($key in 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender', 'HKLM:\SOFTWARE\Microsoft\Windows Defender\Policy Manager') {
            if ("$((Get-ItemProperty -Path $key -Name 'DisableLocalAdminMerge' -ErrorAction SilentlyContinue).DisableLocalAdminMerge)" -eq '1') { $defender.LocalIgnored = $true }
        }
    }
    foreach ($item in $final) {
        if ($defender.Readable) {
            $item.Present = if ($item.Kind -eq 'Process') { Test-ProcessCovered $item.Path $defender.Processes } else { Test-Covered $item.Path $defender.Paths }
        }
    }

    # ---- Other security software, by the names of its running services ----
    $vendors = [ordered]@{
        'ESET' = '^ESET'; 'Sophos' = '^Sophos'; 'Trend Micro' = 'Trend Micro|Deep Security|Apex One'; 'CrowdStrike Falcon' = 'CrowdStrike'
        'SentinelOne' = 'SentinelOne|^Sentinel Agent'; 'Symantec' = 'Symantec'; 'Trellix / McAfee' = 'McAfee|Trellix'; 'Kaspersky' = 'Kaspersky'
        'Bitdefender' = 'Bitdefender'; 'Cortex XDR' = 'Cortex XDR|Traps'; 'Carbon Black' = 'Carbon Black|CbDefense'; 'Webroot' = 'Webroot'
        'Malwarebytes' = 'Malwarebytes'; 'WatchGuard / Panda' = '^Panda |WatchGuard (EPDR|EDR|Endpoint)'; 'Cylance' = 'Cylance'
        'WithSecure / F-Secure' = 'WithSecure|F-Secure'; 'G DATA' = '^G DATA'; 'Avast / AVG' = '^Avast|^AVG '; 'Cisco Secure Endpoint' = 'Cisco Secure Endpoint|Cisco AMP'
        'Check Point Harmony' = 'Harmony Endpoint|Check Point Anti-?Malware'; 'FortiEDR / FortiClient' = 'FortiEDR|FortiClient'; 'Cybereason' = 'Cybereason'
        'Avira' = '^Avira'; 'Emsisoft' = 'Emsisoft'; 'Heimdal' = 'Heimdal'
    }
    $running = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { "$($_.Status)" -eq 'Running' } | ForEach-Object { "$($_.DisplayName)" })
    $other = @()
    foreach ($vendor in $vendors.Keys) {
        if (@($running | Where-Object { $_ -match $vendors[$vendor] }).Count) { $other += $vendor }
    }
    foreach ($product in @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName 'AntiVirusProduct' -ErrorAction SilentlyContinue)) {
        $name = "$($product.displayName)".Trim()
        if ($name -and $name -notmatch 'Defender' -and -not @($other | Where-Object { $name -match [regex]::Escape($_.Split(' ')[0]) }).Count) { $other += $name }
    }

    return [pscustomobject]@{
        Computer    = $env:COMPUTERNAME
        IsCommvault = [bool]$isCommvault
        Role        = ($role -join ', ')
        Version     = $version
        Home        = "$cvHome"
        Products    = @($products | ForEach-Object { "$($_.Name) $($_.Version)".Trim() })
        Needed      = @($final)
        Defender    = [pscustomobject]$defender
        OtherAv     = @($other)
        Notes       = @($notes)
    }
}

# Adds folders and processes to Microsoft Defender's exclusions. Self-contained, for Invoke-Command too.
function Add-DefenderExclusion {
    param([string[]]$Path, [string[]]$Process)
    foreach ($item in @($Path | Where-Object { $_ })) {
        try {
            Add-MpPreference -ExclusionPath $item -ErrorAction Stop
            [pscustomobject]@{ Path = $item; Kind = 'Folder'; Added = $true; Error = '' }
        }
        catch {
            [pscustomobject]@{ Path = $item; Kind = 'Folder'; Added = $false; Error = $_.Exception.Message }
        }
    }
    foreach ($item in @($Process | Where-Object { $_ })) {
        try {
            Add-MpPreference -ExclusionProcess $item -ErrorAction Stop
            [pscustomobject]@{ Path = $item; Kind = 'Process'; Added = $true; Error = '' }
        }
        catch {
            [pscustomobject]@{ Path = $item; Kind = 'Process'; Added = $false; Error = $_.Exception.Message }
        }
    }
}

# An exclusion as shown: a process exclusion says so.
function Format-Exclusion($Item) {
    if ($Item.Kind -eq 'Process') { return "process $($Item.Path)" }
    return "$($Item.Path)"
}

# Whether a name given is this computer.
function Test-ThisComputer([string]$Name) {
    $wanted = "$Name".Trim().ToLowerInvariant()
    if (-not $wanted) { return $false }
    $names = @($env:COMPUTERNAME, 'localhost', '127.0.0.1', '::1')
    try { $names += [Net.Dns]::GetHostEntry($env:COMPUTERNAME).HostName } catch { }
    if (@($names | Where-Object { $_ -and "$_".ToLowerInvariant() -eq $wanted }).Count) { return $true }
    return $wanted -notmatch '^\d+(\.\d+){3}$' -and $wanted.Split('.')[0] -eq "$env:COMPUTERNAME".ToLowerInvariant()
}

# The state of a computer, on the screen.
function Write-ExclusionState($State, [string]$ListFile) {
    Write-Stage "$($State.Computer)"
    if (-not $State.IsCommvault) {
        Write-Info 'No Commvault software here: nothing to exclude.'
        return
    }
    Write-Info "Commvault $($State.Role)$(if ($State.Version) { ", version $($State.Version)" })$(if ($State.Home) { ", in $($State.Home)" })$(if (@($State.Products).Count) { ": $(@($State.Products) -join ', ')" })."
    $d = $State.Defender
    if (-not $d.Installed) {
        Write-Info 'Microsoft Defender: not on this computer.'
    }
    elseif (-not $d.Running) {
        Write-Info 'Microsoft Defender: its service is not running, so it scans nothing.'
    }
    else {
        $mode = switch -Regex ("$($d.Mode)") {
            '^(Normal)?$' { 'on' }
            'Passive' { 'passive (another antivirus is the main one; its exclusions still apply to the scans it makes)' }
            'EDR Block' { 'in EDR block mode' }
            default { "$($d.Mode)" }
        }
        Write-Info "Microsoft Defender: $mode$(if ($d.RealTime -eq $false) { ', real-time protection off' })$(if ($d.Tamper) { ', tamper protection on' })."
        if ($d.LocalIgnored) {
            Write-Warn 'Microsoft Defender ignores the exclusions set on this computer (policy DisableLocalAdminMerge): add them to the GPO or Intune policy that manages it.'
        }
        if (-not $d.Readable) {
            Write-Warn "Microsoft Defender's exclusions cannot be read here$(if ($d.Error) { " ($(Get-ShortError $d.Error))" } else { ' (policy HideExclusionsFromLocalAdmins)' }): which ones are present is unknown."
        }
    }
    if (@($State.OtherAv).Count) {
        Write-Warn "Other security software running: $(@($State.OtherAv) -join ', '). Its exclusions are set in its own console: the list is in $ListFile"
    }
    foreach ($item in @($State.Needed)) {
        if ($item.Present -eq $true) { Write-Ok "$(Format-Exclusion $item)  ($($item.Reason))" }
        elseif ($item.Present -eq $false) { Write-Warn "Missing: $(Format-Exclusion $item)  ($($item.Reason))" }
        else { Write-Info "$(Format-Exclusion $item)  ($($item.Reason))" }
    }
    foreach ($note in @($State.Notes)) { Write-Info $note }
}

# The list for the console of other security software, and for the record.
function Save-ExclusionList($State, [string]$Folder) {
    $file = Join-Path $Folder "$($State.Computer).txt"
    $lines = @(
        "Antivirus exclusions for Commvault on $($State.Computer) (Commvault, Antivirus Exclusions for Windows: https://documentation.commvault.com/v11/software/antivirus_exclusions_for_windows.html), $(Get-Date -Format 'yyyy-MM-dd HH:mm')."
        "Commvault $($State.Role)$(if ($State.Version) { ", version $($State.Version)" }): $(@($State.Products) -join ', ')."
        ''
        'Folders (with everything in them) to exclude:'
    )
    $lines += @($State.Needed | Where-Object { $_.Kind -eq 'Folder' } | ForEach-Object { $_.Path })
    $lines += ''
    $lines += 'Processes (the files they open) to exclude, by their full path:'
    $lines += @($State.Needed | Where-Object { $_.Kind -eq 'Process' } | ForEach-Object { $_.Path })
    $lines += ''
    $lines += 'Why each one:'
    $lines += @($State.Needed | ForEach-Object { "$(Format-Exclusion $_)  -  $($_.Reason)" })
    if (@($State.Notes).Count) {
        $lines += ''
        $lines += @($State.Notes | ForEach-Object { "Note: $_" })
    }
    Set-Content -LiteralPath $file -Value $lines -Encoding UTF8
    return $file
}

# Checks, then adds, on this computer and the servers asked for. Returns the exit code.
function Invoke-CommvaultAvExclusions([string]$LogFolder) {
    $failed = @()
    $extra = @()
    foreach ($path in @($ExtraPath | Where-Object { $_ })) {
        if (Test-Path -LiteralPath $path) { $extra += @{ Path = (Resolve-Path -LiteralPath $path).ProviderPath; Reason = 'given with -ExtraPath' } }
        else { Write-Warn "$path does not exist on this computer: left out." }
    }
    $targets = @([pscustomobject]@{ Name = $env:COMPUTERNAME; Remote = $false; Folders = $extra })
    foreach ($name in @($ComputerName | Where-Object { $_ })) {
        if ((Test-ThisComputer $name) -or @($targets | Where-Object { $_.Name -eq "$name".Trim() }).Count) { continue }
        $targets += [pscustomobject]@{ Name = "$name".Trim(); Remote = $true; Folders = @() }
    }

    $results = @()
    foreach ($target in $targets) {
        $session = $null
        try {
            # ---- Check ----
            if ($target.Remote) {
                $options = @{ ComputerName = $target.Name; SessionOption = (New-PSSessionOption -OpenTimeout 20000); ErrorAction = 'Stop' }
                if ($Credential) { $options.Credential = $Credential }
                $session = New-PSSession @options
                $state = Invoke-Command -Session $session -ScriptBlock ${function:Get-CommvaultAvExclusionState} -ArgumentList (, [object[]]$target.Folders) -ErrorAction Stop
            }
            else {
                $state = Get-CommvaultAvExclusionState -Folders $target.Folders
            }
            $listFile = ''
            if ($state.IsCommvault) { $listFile = Save-ExclusionList -State $state -Folder $LogFolder }
            Write-ExclusionState -State $state -ListFile $listFile
            if (-not $state.IsCommvault) {
                $results += [pscustomobject]@{ Name = $target.Name; Line = 'no Commvault software'; Missing = 0 }
                continue
            }

            $d = $state.Defender
            $total = @($state.Needed).Count
            $missing = @($state.Needed | Where-Object { $_.Present -eq $false }).Count
            $usable = $d.Installed -and $d.Running -and -not $d.LocalIgnored
            if (-not $usable) {
                $why = if (-not $d.Installed) { 'Microsoft Defender is not on it' } elseif (-not $d.Running) { 'Microsoft Defender is not running' } else { "Microsoft Defender's exclusions come from a policy" }
                $results += [pscustomobject]@{ Name = $state.Computer; Line = "$total exclusions needed; $why$(if (@($state.OtherAv).Count) { ", set them in $(@($state.OtherAv) -join ', ')" }) (list: $listFile)"; Missing = 0 }
                continue
            }
            $toAdd = @(if ($d.Readable) { $state.Needed | Where-Object { $_.Present -eq $false } } else { $state.Needed })
            if ($d.Readable) {
                if ($missing) { Write-Warn "$($total - $missing) of $total exclusions are in Microsoft Defender: $missing missing." }
                else { Write-Ok "All $total exclusions are in Microsoft Defender." }
            }
            if (-not $toAdd.Count) {
                $results += [pscustomobject]@{ Name = $state.Computer; Line = "all $total exclusions in Microsoft Defender"; Missing = 0 }
                continue
            }

            # ---- Add ----
            $what = if ($d.Readable) { "the $($toAdd.Count) missing exclusions" } else { "the $($toAdd.Count) exclusions (those present stay as they are)" }
            $go = if ($AnalyzeOnly) { $false } elseif ($Silent) { $true } else { Read-YesNo "Add $what to Microsoft Defender on $($state.Computer)?" }
            if (-not $go) {
                $results += [pscustomobject]@{ Name = $state.Computer; Line = $(if ($d.Readable) { "$missing of $total exclusions missing in Microsoft Defender" } else { "$total exclusions needed, Microsoft Defender's list unreadable" }); Missing = [math]::Max($missing, [int](-not $d.Readable)) }
                continue
            }
            Write-Stage "Adding $what to Microsoft Defender on $($state.Computer)"
            $paths = [string[]]@($toAdd | Where-Object { $_.Kind -eq 'Folder' } | ForEach-Object { $_.Path })
            $processes = [string[]]@($toAdd | Where-Object { $_.Kind -eq 'Process' } | ForEach-Object { $_.Path })
            $added = if ($target.Remote) {
                @(Invoke-Command -Session $session -ScriptBlock ${function:Add-DefenderExclusion} -ArgumentList $paths, $processes -ErrorAction Stop)
            }
            else {
                @(Add-DefenderExclusion -Path $paths -Process $processes)
            }
            foreach ($result in $added) {
                if ($result.Added) { Write-Ok "Added: $(Format-Exclusion $result)" }
                else { Write-Warn "Not added: $(Format-Exclusion $result) ($(Get-ShortError $result.Error))" }
            }

            # ---- Check again ----
            $after = if ($target.Remote) {
                Invoke-Command -Session $session -ScriptBlock ${function:Get-CommvaultAvExclusionState} -ArgumentList (, [object[]]$target.Folders) -ErrorAction Stop
            }
            else {
                Get-CommvaultAvExclusionState -Folders $target.Folders
            }
            if (-not $after.Defender.Readable) {
                Write-Info 'Microsoft Defender does not show its exclusions here: they could not be checked again.'
                $results += [pscustomobject]@{ Name = $state.Computer; Line = "$(@($added | Where-Object { $_.Added }).Count) of $($toAdd.Count) exclusions added (not checked again)"; Missing = @($added | Where-Object { -not $_.Added }).Count }
                continue
            }
            $left = @($after.Needed | Where-Object { $_.Present -eq $false })
            if ($left.Count) {
                foreach ($item in $left) { Write-Warn "Still missing: $(Format-Exclusion $item)" }
                Write-Warn 'Microsoft Defender did not keep them: its exclusions may be managed by Intune or Defender for Endpoint (tamper protection for exclusions).'
            }
            else {
                Write-Ok "All $(@($after.Needed).Count) exclusions are now in Microsoft Defender."
            }
            $results += [pscustomobject]@{ Name = $state.Computer; Line = $(if ($left.Count) { "$($left.Count) of $(@($after.Needed).Count) exclusions still missing" } else { "all $(@($after.Needed).Count) exclusions in Microsoft Defender (added $(@($added | Where-Object { $_.Added }).Count))" }); Missing = $left.Count }
        }
        catch {
            Write-Warn "$($target.Name): not read ($(Get-ShortError $_.Exception.Message))"
            $failed += $target.Name
            $results += [pscustomobject]@{ Name = $target.Name; Line = "not read: $(Get-ShortError $_.Exception.Message)"; Missing = 0 }
        }
        finally {
            if ($session) { Remove-PSSession -Session $session -ErrorAction SilentlyContinue }
        }
    }

    if ($targets.Count -gt 1) {
        Write-Stage 'Summary'
        foreach ($result in $results) {
            if ($result.Missing -or $failed -contains $result.Name) { Write-Warn "$($result.Name): $($result.Line)" }
            else { Write-Info "$($result.Name): $($result.Line)" }
        }
    }
    if ($failed.Count -or @($results | Where-Object { $_.Missing }).Count) { return 1 }
    return 0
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
    $logs = Join-Path $env:ProgramData 'MOSE\Commvault-AvExclusions'
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    $transcript = $false
    $logFile = Join-Path $logs "Set-CommvaultAvExclusions_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
    try { Start-Transcript -LiteralPath $logFile | Out-Null; $transcript = $true } catch { }
    $exitCode = 1
    try {
        $exitCode = @(Invoke-CommvaultAvExclusions -LogFolder $logs)[-1]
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
