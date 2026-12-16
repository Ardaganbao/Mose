<#
.SYNOPSIS
    Checks the antivirus exclusions Veeam Backup & Replication needs (Veeam KB1999) on a Veeam server, and adds the
    missing ones to Microsoft Defender.

.DESCRIPTION
    Run it as an administrator on a Veeam server: the backup server, a proxy, a repository, a mount server...
    1. The Veeam components installed (Programs and Features) and the exclusions KB1999 gives for each: their
       folders, the guest catalog and vPower NFS folders (from the registry), a custom log folder, the local
       PostgreSQL of the configuration database and, on the backup server, the folders of its Windows backup
       repositories (read with the Veeam PowerShell module).
    2. The antivirus: Microsoft Defender (active or passive, its exclusions, a policy that ignores the ones set on
       the computer) and the other security software running (ESET, Sophos, SentinelOne...).
    3. Each exclusion needed: present in Microsoft Defender (itself, or a folder above it) or missing.
    4. After a confirmation, the missing ones are added to Microsoft Defender (Add-MpPreference), then read again.
    Other security software is set in its own console: the list for it is saved in
    C:\ProgramData\MOSE\Veeam-AvExclusions\<computer>.txt, with a transcript of each run.
    C:\VeeamFLR, where Veeam mounts the disks of backups, is left out unless -IncludeVeeamFlr: Defender does not scan
    an excluded folder even when Veeam asks it to (SureBackup's malware scan, Scan Backup, secure restore).
    Exit code 0 when every exclusion needed is in Microsoft Defender at the end (or Defender is not used), 1 when
    some are missing or a server could not be read.

.PARAMETER ComputerName
    Other Veeam servers (proxies, repositories...) to check and set too, over PowerShell remoting (WinRM). From the
    backup server, their repositories' folders are included.

.PARAMETER ManagedServers
    On the backup server: also every Windows server of the backup infrastructure (Get-VBRServer), over PowerShell
    remoting.

.PARAMETER Credential
    The account for -ComputerName and -ManagedServers (default: the account running this).

.PARAMETER ExtraPath
    Other folders to exclude on this computer: a backup repository Veeam does not list here, the cache of a WAN
    accelerator or a CDP proxy, an instant recovery write cache moved elsewhere...

.PARAMETER IncludeVeeamFlr
    Also excludes C:\VeeamFLR (Veeam's advice when no malware scan of backups is used).

.PARAMETER AnalyzeOnly
    Only the check: nothing is added.

.PARAMETER Silent
    Asks nothing: adds the missing exclusions to Microsoft Defender wherever it applies the exclusions set on the
    computer. For the Script Manager's Silent tick box, a remote session or a scheduled task.

.NOTES
    Run as Administrator. Veeam KB1999: https://www.veeam.com/kb1999
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName,

    [switch]$ManagedServers,

    [pscredential]$Credential,

    [string[]]$ExtraPath,

    [switch]$IncludeVeeamFlr,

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

# What a computer needs (Veeam KB1999) and what Microsoft Defender has there. Self-contained, so that it also runs on
# other servers (Invoke-Command). $Folders: @{ Path; Reason } to exclude too (repositories, -ExtraPath).
# $RepositoriesRead: the backup server gave this computer's repositories (none means none).
function Get-VeeamAvExclusionState {
    param(
        [object[]]$Folders,
        [bool]$IncludeVeeamFlr,
        [bool]$RepositoriesRead
    )

    $pf = if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }
    $pf86 = if (${env:ProgramFiles(x86)}) { ${env:ProgramFiles(x86)} } else { $pf }
    $cpf = if ($env:CommonProgramW6432) { $env:CommonProgramW6432 } else { $env:CommonProgramFiles }
    $cpf86 = if (${env:CommonProgramFiles(x86)}) { ${env:CommonProgramFiles(x86)} } else { $cpf }
    $pd = $env:ProgramData
    $win = $env:windir
    $drive = $env:SystemDrive
    $users = if ($env:PUBLIC) { Split-Path -Parent $env:PUBLIC } else { "$drive\Users" }

    # A path as Defender compares it: variables expanded, lower case, no final \ (but C:\).
    function ConvertTo-Key([string]$Path) {
        $key = [Environment]::ExpandEnvironmentVariables("$Path").Trim().ToLowerInvariant()
        if ($key -match '^[a-z]:\\?$') { return $key.Substring(0, 2) + '\' }
        return $key.TrimEnd('\')
    }

    # Whether one of $By excludes $Path: the same, a folder above it, or a pattern (*) matching it or a folder above.
    function Test-Covered([string]$Path, [string[]]$By) {
        $key = ConvertTo-Key $Path
        foreach ($entry in @($By | Where-Object { $_ })) {
            $other = ConvertTo-Key $entry
            if ($other -eq $key) { return $true }
            $prefix = if ($other.EndsWith('\')) { $other } else { "$other\" }
            if ($key.StartsWith($prefix)) { return $true }
            if ($other -match '[*?]') {
                # A pattern needed itself (Temp\VeeamForeignSessionContext*) is matched as text: Temp\* covers it.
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

    $needed = New-Object System.Collections.Generic.List[object]
    $notes = New-Object System.Collections.Generic.List[string]
    function Add-Needed([string]$Path, [string]$Reason) {
        $Path = "$Path".Trim()
        if (-not $Path) { return }
        # A folder named with a pattern keeps its final \ (KB1999's VeeamForeignSessionContext*\).
        $folderPattern = $Path -match '[*?][^\\]*\\$'
        if ($Path -match '^[A-Za-z]:\\?$') { $Path = $Path.Substring(0, 2) + '\' }
        elseif (-not $folderPattern) { $Path = $Path.TrimEnd('\') }
        $key = ConvertTo-Key $Path
        foreach ($item in $needed) {
            if ((ConvertTo-Key $item.Path) -eq $key) { return }
        }
        $needed.Add([pscustomobject]@{ Path = $Path; Reason = $Reason; Present = $null })
    }

    function Get-RegistryValue([string]$Key, [string]$Name) {
        $value = (Get-ItemProperty -Path $Key -Name $Name -ErrorAction SilentlyContinue).$Name
        if ($value) { return [Environment]::ExpandEnvironmentVariables("$value").Trim() }
        return ''
    }

    # ---- Veeam installed here ----
    $products = @(Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { "$($_.DisplayName)" -match '^Veeam' } |
        ForEach-Object { [pscustomobject]@{ Name = "$($_.DisplayName)".Trim(); Version = "$($_.DisplayVersion)".Trim() } } |
        Sort-Object -Property Name, Version -Unique)
    # The product, or nothing (a single object returned has no .Count in Windows PowerShell 5.1).
    function Get-Product([string]$Pattern) { return $products | Where-Object { $_.Name -match $Pattern } | Select-Object -First 1 }

    $isServer = [bool](Get-Product '^Veeam Backup (&|and) Replication Server') -or [bool](Get-Service -Name 'VeeamBackupSvc' -ErrorAction SilentlyContinue)
    $isConsole = [bool](Get-Product '^Veeam Backup (&|and) Replication Console')
    $isManager = [bool](Get-Product '^Veeam Backup Enterprise Manager')

    # The version decides a few paths (KB1999: "12.3.2 and older", "13 and newer"); 0 when unknown: both.
    $major = 0
    foreach ($product in @($products | Where-Object { $_.Name -match '^Veeam (Backup (&|and) Replication|Backup Transport|Installer Service|Mount Service|Backup vPowerNFS|Backup Enterprise Manager)' })) {
        if ($product.Version -match '^(\d+)\.' -and [int]$Matches[1] -gt $major) { $major = [int]$Matches[1] }
    }
    $transport = @()
    if ($major -eq 0 -or $major -ge 13) { $transport += "$pf\Veeam\Backup Transport" }
    if ($major -lt 13) { $transport += "$pf86\Veeam\Backup Transport" }
    foreach ($candidate in "$pf\Veeam\Backup Transport", "$pf86\Veeam\Backup Transport") {
        if ($transport -notcontains $candidate -and (Test-Path -LiteralPath $candidate)) { $transport += $candidate }
    }
    $flat = @()
    if ($major -lt 13) { $flat += "$win\Temp\*\veeamflr-*.flat" }
    if ($major -eq 0 -or $major -ge 13) { $flat += "$win\SystemTemp\*\veeamflr-*.flat" }

    # KB1999's packages, as Programs and Features names them.
    $packages = @(
        @{ Pattern = '^Veeam Installer Service'; Paths = @("$win\Veeam\Backup") }
        @{ Pattern = '^Veeam Backup Transport'; Paths = $transport }
        @{ Pattern = '^Veeam Guest Interaction Proxy'; Paths = @("$pf\Veeam\Veeam Guest Interaction Service") }
        @{ Pattern = '^Veeam CDP Proxy'; Paths = @("$pf\Veeam\CDP Proxy Service") }
        @{ Pattern = '^Veeam (Backup )?vPower ?NFS'; Paths = @("$pf86\Veeam\vPowerNFS") }
        @{ Pattern = '^Veeam Hyper-V Integration'; Paths = @("$pf\Veeam\Hyper-V Integration") }
        @{ Pattern = '^Veeam Mount Service'; Paths = @("$cpf\Veeam\Backup and Replication") + $flat }
        @{ Pattern = '^Veeam WAN Accelerator'; Paths = @("$pf\Veeam\WAN Accelerator Service") }
        @{ Pattern = '^Veeam Remote Tape Access'; Paths = @("$pf86\Veeam\Backup Tape") }
        @{ Pattern = '^Veeam Backup Cloud Gateway'; Paths = @("$pf86\Veeam\Backup Gate") }
        @{ Pattern = '^Veeam Threat Hunter'; Paths = @("$pf\Veeam\Backup and Replication\Threat Hunter") }
        @{ Pattern = '^Veeam Transaction Log Backup'; Paths = @("$cpf\Veeam\Backup and Replication\Log Backup Service") }
    )
    $installedPackages = @()
    foreach ($package in $packages) {
        $product = Get-Product $package.Pattern
        if ($product) { $installedPackages += [pscustomobject]@{ Name = $product.Name; Paths = $package.Paths } }
    }
    $isVeeam = $isServer -or $isConsole -or $isManager -or $installedPackages.Count -gt 0
    $role = @()
    if ($isServer) { $role += 'backup server' }
    if ($isConsole -and -not $isServer) { $role += 'console' }
    if ($isManager) { $role += 'Enterprise Manager' }
    if (-not $role -and $installedPackages.Count) { $role += 'backup infrastructure component' }

    if ($isVeeam) {
        # ---- KB1999's lists ----
        if ($isServer -or $isConsole) {
            $name = if ($isServer) { 'Veeam backup server' } else { 'Veeam console' }
            foreach ($path in "$pf\Veeam", "$pf86\Veeam", "$cpf\Veeam", "$cpf86\Veeam", "$win\Veeam", "$pd\Veeam") { Add-Needed $path $name }
            foreach ($path in $flat) { Add-Needed $path "$name, file-level restore" }
            foreach ($path in "$win\Temp\VeeamBackup", "$win\Temp\VeeamBackupTemp", "$win\Temp\veeamdumprecorder") { Add-Needed $path $name }
            Add-Needed "$users\*\AppData\Local\Veeam\Backup" "$name, each user's folder"
        }
        if ($isServer) {
            Add-Needed "$win\SystemTemp\veeam-*.json" 'Veeam backup server'
            Add-Needed "$win\Temp\VeeamForeignSessionContext*\" 'Veeam backup server, inline entropy analysis of malware detection'
            if (@(Get-Service -Name 'postgresql*' -ErrorAction SilentlyContinue).Count -and (Test-Path -LiteralPath "$pf\PostgreSQL")) {
                Add-Needed "$pf\PostgreSQL" 'PostgreSQL of the Veeam configuration database'
            }
            elseif (@(Get-Service -Name 'MSSQL*' -ErrorAction SilentlyContinue).Count) {
                $notes.Add("SQL Server runs here: when it holds Veeam's configuration database, Microsoft's antivirus exclusions for SQL Server apply to it (not set by this script).")
            }
        }
        if ($isManager) {
            foreach ($path in "$pf\Veeam", "$cpf\Veeam", "$pd\Veeam") { Add-Needed $path 'Veeam Backup Enterprise Manager' }
        }
        if ($isServer -or $isManager) {
            $catalog = Get-RegistryValue 'HKLM:\SOFTWARE\Veeam\Veeam Backup Catalog' 'CatalogPath'
            if (-not $catalog -and (Test-Path -LiteralPath "$drive\VBRCatalog")) { $catalog = "$drive\VBRCatalog" }
            if ($catalog) { Add-Needed $catalog 'Veeam guest catalog (CatalogPath)' }
        }
        foreach ($key in 'HKLM:\SOFTWARE\Veeam\Veeam Backup and Replication', 'HKLM:\SOFTWARE\Veeam\Veeam Backup Reporting') {
            $logs = Get-RegistryValue $key 'LogDirectory'
            if ($logs) { Add-Needed $logs 'Veeam logs, moved (LogDirectory)' }
        }
        if ($isServer -or (Get-Product '^Veeam (Backup )?vPower ?NFS')) {
            foreach ($key in 'HKLM:\SOFTWARE\Wow6432Node\Veeam\Veeam NFS', 'HKLM:\SOFTWARE\Veeam\Veeam NFS') {
                $nfs = Get-RegistryValue $key 'RootFolder'
                if ($nfs) { Add-Needed $nfs 'vPower NFS folder (RootFolder)'; break }
            }
        }
        foreach ($path in "$pd\Veeam", "$win\Temp\Veeam", "$win\Temp\VeeamBackupTemp") { Add-Needed $path 'every Veeam component' }
        foreach ($package in $installedPackages) {
            foreach ($path in $package.Paths) { Add-Needed $path $package.Name }
        }

        if ($isServer -or $isConsole -or (Get-Product '^Veeam Mount Service')) {
            if ($IncludeVeeamFlr) {
                Add-Needed "$drive\VeeamFLR" 'disks of backups mounted for restores (-IncludeVeeamFlr)'
            }
            else {
                $notes.Add("$drive\VeeamFLR is not excluded: Defender would not scan it either when Veeam asks it to (SureBackup's malware scan, Scan Backup, secure restore). Veeam advises excluding it when those scans are not used: -IncludeVeeamFlr.")
            }
        }
        if (Get-Product '^Veeam CDP Proxy') {
            if (Test-Path -LiteralPath "$drive\VeeamCDP") { Add-Needed "$drive\VeeamCDP" 'cache of the Veeam CDP proxy' }
            else { $notes.Add('Veeam CDP proxy: its cache folder (set on the proxy in the console) is to add with -ExtraPath.') }
        }
        if (Get-Product '^Veeam WAN Accelerator') {
            $notes.Add('Veeam WAN accelerator: its cache folder (set on the accelerator in the console) is to add with -ExtraPath.')
        }

        foreach ($folder in @($Folders | Where-Object { $_ })) {
            if ("$($folder.Path)" -match '^[A-Za-z]:\\') { Add-Needed "$($folder.Path)" "$($folder.Reason)" }
        }
        if (-not $RepositoriesRead -and ($isServer -or (Get-Product '^Veeam (Backup Transport|Mount Service)')) -and -not @($Folders | Where-Object { $_ }).Count) {
            if ($isServer) { $notes.Add("Backup repositories on this server: Veeam's list was not read, give their folders with -ExtraPath.") }
            else { $notes.Add('Backup repositories on this computer: the backup server knows their folders (run this there with -ComputerName or -ManagedServers), or give them with -ExtraPath.') }
        }
    }

    # A folder inside another one needed is excluded with it.
    $final = @()
    for ($i = 0; $i -lt $needed.Count; $i++) {
        $others = @(for ($j = 0; $j -lt $needed.Count; $j++) { if ($j -ne $i) { $needed[$j].Path } })
        if (-not (Test-Covered $needed[$i].Path $others)) { $final += $needed[$i] }
    }

    # ---- Microsoft Defender ----
    $defender = [ordered]@{ Installed = $false; Running = $false; Mode = ''; RealTime = $null; Tamper = $null; Readable = $false; LocalIgnored = $false; Paths = @(); Error = '' }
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
                $paths = @((Get-MpPreference -ErrorAction Stop).ExclusionPath | Where-Object { $_ } | ForEach-Object { "$_" })
                # HideExclusionsFromLocalAdmins: "N/A: Must be an administrator to view exclusions".
                if (@($paths | Where-Object { $_ -match '^N/A' }).Count) { $paths = @() }
                else { $defender.Readable = $true }
                $defender.Paths = $paths
            }
            catch { $defender.Error = $_.Exception.Message }
        }
        foreach ($key in 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender', 'HKLM:\SOFTWARE\Microsoft\Windows Defender\Policy Manager') {
            if ("$((Get-ItemProperty -Path $key -Name 'DisableLocalAdminMerge' -ErrorAction SilentlyContinue).DisableLocalAdminMerge)" -eq '1') { $defender.LocalIgnored = $true }
        }
    }
    foreach ($item in $final) {
        if ($defender.Readable) { $item.Present = Test-Covered $item.Path $defender.Paths }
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
    # Windows 10 and 11 also name it in the Security Center (Windows Server has none).
    foreach ($product in @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName 'AntiVirusProduct' -ErrorAction SilentlyContinue)) {
        $name = "$($product.displayName)".Trim()
        if ($name -and $name -notmatch 'Defender' -and -not @($other | Where-Object { $name -match [regex]::Escape($_.Split(' ')[0]) }).Count) { $other += $name }
    }

    return [pscustomobject]@{
        Computer = $env:COMPUTERNAME
        IsVeeam  = [bool]$isVeeam
        IsServer = [bool]$isServer
        Role     = ($role -join ', ')
        Major    = $major
        Products = @($products | ForEach-Object { "$($_.Name) $($_.Version)".Trim() })
        Needed   = @($final)
        Defender = [pscustomobject]$defender
        OtherAv  = @($other)
        Notes    = @($notes)
    }
}

# Adds paths to Microsoft Defender's exclusions. Self-contained, for Invoke-Command too.
function Add-DefenderExclusion {
    param([string[]]$Path)
    foreach ($item in @($Path | Where-Object { $_ })) {
        try {
            Add-MpPreference -ExclusionPath $item -ErrorAction Stop
            [pscustomobject]@{ Path = $item; Added = $true; Error = '' }
        }
        catch {
            [pscustomobject]@{ Path = $item; Added = $false; Error = $_.Exception.Message }
        }
    }
}

# A PowerShell 7 that works, for Veeam 13's module. Each one found is started once before it is used: an installation
# can be damaged (one of its files missing) and crash as it starts. Throws with the reason when none works.
function Find-PowerShell7([version]$Required) {
    # What a damaged one writes as errors is read here, and must not stop this.
    $ErrorActionPreference = 'Continue'
    $found = @(@(Get-Command -Name 'pwsh.exe' -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source }) + (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe') |
        Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -Unique)
    if ($found.Count -eq 0) { throw "The Veeam PowerShell module needs PowerShell $Required, which is not installed here." }
    $problems = @()
    foreach ($path in $found) {
        $text = ''
        try { $text = @(& $path -NoProfile -NonInteractive -Command '$PSVersionTable.PSVersion.ToString()' 2>&1 | ForEach-Object { "$_" }) -join "`n" }
        catch { $text = $_.Exception.Message }
        if ($text -match '(?m)^\s*(\d+\.\d+\.\d+)(-\S+)?\s*$') {
            if ([version]$Matches[1] -ge $Required) { return $path }
            $problems += "$path is PowerShell $($Matches[1]), and $Required or later is needed"
        }
        elseif ($text -match "Could not load file or assembly '([^',]+)") { $problems += "$path crashes as it starts, its file $($Matches[1]).dll is missing or damaged" }
        else { $problems += "$path does not start" }
    }
    throw "The Veeam PowerShell module needs PowerShell 7, which does not work here: $($problems -join '; '). Repair or reinstall PowerShell 7, then run this again."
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

# On the backup server: its backup repositories (name, local path, server) and its Windows servers, read with the
# Veeam PowerShell module in its own process (PowerShell 7 for Veeam 13).
function Get-VeeamInfrastructure([string]$LogFolder) {
    $module = Get-VeeamModuleHost
    if (-not $module) { throw 'the Veeam PowerShell module is not on this server.' }
    $script = @'
param([string]$Manifest)
$ErrorActionPreference = 'Stop'
Import-Module $Manifest -WarningAction SilentlyContinue
$connect = @{ Server = 'localhost' }
if ((Get-Command Connect-VBRServer).Parameters.ContainsKey('ForceAcceptTlsCertificate')) { $connect.ForceAcceptTlsCertificate = $true }
Connect-VBRServer @connect
try {
    $servers = @(Get-VBRServer)
    $byId = @{}
    foreach ($server in $servers) { $byId["$($server.Id)"] = $server }
    $repositories = @(Get-VBRBackupRepository)
    try {
        foreach ($scaleOut in @(Get-VBRBackupRepository -ScaleOut)) {
            foreach ($extent in @($scaleOut.Extent)) { if ($extent.Repository) { $repositories += $extent.Repository } }
        }
    }
    catch { }
    $list = @(foreach ($repository in $repositories) {
        $path = ''
        foreach ($name in 'FriendlyPath', 'Path') {
            if (-not $path -and $repository.PSObject.Properties[$name]) {
                $value = "$($repository.$name)"
                if ($value -match '^[A-Za-z]:\\') { $path = $value }
            }
        }
        $server = $null
        if ($repository.PSObject.Properties['HostId']) { $server = $byId["$($repository.HostId)"] }
        if (-not $server -and $repository.PSObject.Properties['Host'] -and $repository.Host) { $server = $repository.Host }
        [pscustomobject]@{ Name = "$($repository.Name)"; Path = $path; Host = "$($server.Name)"; HostType = "$($server.Type)" }
    })
    $windows = @($servers | Where-Object { "$($_.Type)" -eq 'Windows' } | ForEach-Object { "$($_.Name)" })
    'MOSE-JSON:' + (ConvertTo-Json -InputObject @{ Repositories = $list; WindowsServers = $windows } -Depth 4 -Compress)
}
finally {
    Disconnect-VBRServer -ErrorAction SilentlyContinue
}
'@
    $file = Join-Path $LogFolder "ReadInfrastructure_$(Get-Date -Format 'yyyyMMdd_HHmmss').ps1"
    Set-Content -LiteralPath $file -Value $script -Encoding UTF8
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $lines = @(& $module.Exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $file -Manifest $module.Manifest 2>&1 | ForEach-Object { "$_" })
    }
    finally {
        $ErrorActionPreference = $previous
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    }
    $json = @($lines | Where-Object { $_ -match '^MOSE-JSON:' } | Select-Object -Last 1)
    if (-not $json.Count) {
        $why = @($lines | Where-Object { $_.Trim() } | Select-Object -Last 2) -join ' '
        throw "the Veeam PowerShell module gave no answer$(if ($why) { ": $why" })."
    }
    $data = ($json[0] -replace '^MOSE-JSON:', '') | ConvertFrom-Json
    return [pscustomobject]@{
        Repositories   = @($data.Repositories | Where-Object { $_ })
        WindowsServers = @($data.WindowsServers | Where-Object { $_ })
    }
}

# Whether a name Veeam gives is this computer.
function Test-ThisComputer([string]$Name) {
    $wanted = "$Name".Trim().ToLowerInvariant()
    if (-not $wanted) { return $false }
    $names = @($env:COMPUTERNAME, 'localhost', '127.0.0.1', '::1', 'this server')
    try { $names += [Net.Dns]::GetHostEntry($env:COMPUTERNAME).HostName } catch { }
    try { $names += @(Get-NetIPAddress -ErrorAction Stop | ForEach-Object { "$($_.IPAddress)" }) } catch { }
    if (@($names | Where-Object { $_ -and "$_".ToLowerInvariant() -eq $wanted }).Count) { return $true }
    return $wanted -notmatch '^\d+(\.\d+){3}$' -and $wanted.Split('.')[0] -eq "$env:COMPUTERNAME".ToLowerInvariant()
}

# Whether two server names are the same server (srv01 and srv01.contoso.local).
function Test-SameServer([string]$A, [string]$B) {
    $a = "$A".Trim().ToLowerInvariant()
    $b = "$B".Trim().ToLowerInvariant()
    if (-not $a -or -not $b) { return $false }
    if ($a -eq $b) { return $true }
    if ($a -match '^\d+(\.\d+){3}$' -or $b -match '^\d+(\.\d+){3}$') { return $false }
    return $a.Split('.')[0] -eq $b.Split('.')[0]
}

# The folders of the repositories Veeam lists on a server (or on this one with -Local), as @{ Path; Reason }.
function Get-RepositoryFolder($Infrastructure, [string]$Server, [switch]$Local) {
    if (-not $Infrastructure) { return }
    foreach ($repository in @($Infrastructure.Repositories)) {
        if (-not $repository.Path) { continue }
        $here = "$($repository.HostType)" -eq 'Local' -or (Test-ThisComputer $repository.Host)
        $mine = if ($Local) { $here } else { -not $here -and (Test-SameServer $repository.Host $Server) }
        if ($mine) { @{ Path = "$($repository.Path)"; Reason = "backup repository $($repository.Name)" } }
    }
}

# The state of a computer, on the screen.
function Write-ExclusionState($State, [string]$ListFile) {
    Write-Stage "$($State.Computer)"
    if (-not $State.IsVeeam) {
        Write-Info 'No Veeam Backup & Replication component here: nothing to exclude.'
        return
    }
    Write-Info "Veeam $($State.Role)$(if ($State.Major) { ", version $($State.Major)" }): $(@($State.Products) -join ', ')."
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
        if ($item.Present -eq $true) { Write-Ok "$($item.Path)  ($($item.Reason))" }
        elseif ($item.Present -eq $false) { Write-Warn "Missing: $($item.Path)  ($($item.Reason))" }
        else { Write-Info "$($item.Path)  ($($item.Reason))" }
    }
    foreach ($note in @($State.Notes)) { Write-Info $note }
}

# The list for the console of other security software, and for the record.
function Save-ExclusionList($State, [string]$Folder) {
    $file = Join-Path $Folder "$($State.Computer).txt"
    $lines = @(
        "Antivirus exclusions for Veeam Backup & Replication on $($State.Computer) (Veeam KB1999, https://www.veeam.com/kb1999), $(Get-Date -Format 'yyyy-MM-dd HH:mm')."
        "Veeam $($State.Role): $(@($State.Products) -join ', ')."
        ''
        'Folders (with everything in them) and files to exclude:'
    )
    $lines += @($State.Needed | ForEach-Object { $_.Path })
    $lines += ''
    $lines += 'Why each one:'
    $lines += @($State.Needed | ForEach-Object { "$($_.Path)  -  $($_.Reason)" })
    if (@($State.Notes).Count) {
        $lines += ''
        $lines += @($State.Notes | ForEach-Object { "Note: $_" })
    }
    Set-Content -LiteralPath $file -Value $lines -Encoding UTF8
    return $file
}

function Get-MissingCount($State) {
    return @($State.Needed | Where-Object { $_.Present -eq $false }).Count
}

# Checks, then adds, on this computer and the servers asked for. Returns the exit code.
function Invoke-VeeamAvExclusions([string]$LogFolder) {
    $failed = @()
    $infrastructure = $null
    if (Get-Service -Name 'VeeamBackupSvc' -ErrorAction SilentlyContinue) {
        Write-Stage 'Reading the backup repositories from Veeam (Veeam PowerShell module)'
        try {
            $infrastructure = Get-VeeamInfrastructure -LogFolder $LogFolder
            $local = @($infrastructure.Repositories | Where-Object { $_.Path -and ("$($_.HostType)" -eq 'Local' -or (Test-ThisComputer $_.Host)) })
            Write-Info "$(@($infrastructure.Repositories).Count) repositories, $($local.Count) of them with a folder on this server; $(@($infrastructure.WindowsServers).Count) other Windows servers in the backup infrastructure."
        }
        catch {
            Write-Warn "The repositories were not read: $($_.Exception.Message) Give their folders with -ExtraPath."
        }
    }
    elseif ($ManagedServers) {
        Write-Warn '-ManagedServers works on the Veeam backup server only: this computer has no Veeam Backup Service. Name the servers with -ComputerName.'
    }

    # ---- The computers ----
    $extra = @()
    foreach ($path in @($ExtraPath | Where-Object { $_ })) {
        if (Test-Path -LiteralPath $path) { $extra += @{ Path = (Resolve-Path -LiteralPath $path).ProviderPath; Reason = 'given with -ExtraPath' } }
        else { Write-Warn "$path does not exist on this computer: left out." }
    }
    $folders = @(Get-RepositoryFolder -Infrastructure $infrastructure -Local)
    $folders += $extra
    $targets = @([pscustomobject]@{ Name = $env:COMPUTERNAME; Remote = $false; Folders = $folders; Read = [bool]$infrastructure })
    $names = @($ComputerName | Where-Object { $_ })
    if ($ManagedServers -and $infrastructure) { $names += @($infrastructure.WindowsServers) }
    foreach ($name in $names) {
        if ((Test-ThisComputer $name) -or @($targets | Where-Object { Test-SameServer $_.Name $name }).Count) { continue }
        $targets += [pscustomobject]@{
            Name    = "$name".Trim()
            Remote  = $true
            Folders = @(Get-RepositoryFolder -Infrastructure $infrastructure -Server "$name".Trim())
            Read    = [bool]$infrastructure
        }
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
                $state = Invoke-Command -Session $session -ScriptBlock ${function:Get-VeeamAvExclusionState} -ArgumentList $target.Folders, $IncludeVeeamFlr.IsPresent, $target.Read -ErrorAction Stop
            }
            else {
                $state = Get-VeeamAvExclusionState -Folders $target.Folders -IncludeVeeamFlr $IncludeVeeamFlr.IsPresent -RepositoriesRead $target.Read
            }
            $listFile = ''
            if ($state.IsVeeam) { $listFile = Save-ExclusionList -State $state -Folder $LogFolder }
            Write-ExclusionState -State $state -ListFile $listFile
            if (-not $state.IsVeeam) {
                $results += [pscustomobject]@{ Name = $target.Name; Line = 'no Veeam component'; Missing = 0 }
                continue
            }

            $d = $state.Defender
            $total = @($state.Needed).Count
            $missing = Get-MissingCount $state
            $usable = $d.Installed -and $d.Running -and -not $d.LocalIgnored
            if (-not $usable) {
                $why = if (-not $d.Installed) { 'Microsoft Defender is not on it' } elseif (-not $d.Running) { 'Microsoft Defender is not running' } else { "Microsoft Defender's exclusions come from a policy" }
                $results += [pscustomobject]@{ Name = $state.Computer; Line = "$total exclusions needed; $why$(if (@($state.OtherAv).Count) { ", set them in $(@($state.OtherAv) -join ', ')" }) (list: $listFile)"; Missing = 0 }
                continue
            }
            $toAdd = @(if ($d.Readable) { $state.Needed | Where-Object { $_.Present -eq $false } | ForEach-Object { $_.Path } } else { $state.Needed | ForEach-Object { $_.Path } })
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
            $added = if ($target.Remote) {
                @(Invoke-Command -Session $session -ScriptBlock ${function:Add-DefenderExclusion} -ArgumentList (, [string[]]$toAdd) -ErrorAction Stop)
            }
            else {
                @(Add-DefenderExclusion -Path $toAdd)
            }
            foreach ($result in $added) {
                if ($result.Added) { Write-Ok "Added: $($result.Path)" }
                else { Write-Warn "Not added: $($result.Path) ($(Get-ShortError $result.Error))" }
            }

            # ---- Check again ----
            $after = if ($target.Remote) {
                Invoke-Command -Session $session -ScriptBlock ${function:Get-VeeamAvExclusionState} -ArgumentList $target.Folders, $IncludeVeeamFlr.IsPresent, $target.Read -ErrorAction Stop
            }
            else {
                Get-VeeamAvExclusionState -Folders $target.Folders -IncludeVeeamFlr $IncludeVeeamFlr.IsPresent -RepositoriesRead $target.Read
            }
            if (-not $after.Defender.Readable) {
                Write-Info 'Microsoft Defender does not show its exclusions here: they could not be checked again.'
                $results += [pscustomobject]@{ Name = $state.Computer; Line = "$(@($added | Where-Object { $_.Added }).Count) of $($toAdd.Count) exclusions added (not checked again)"; Missing = @($added | Where-Object { -not $_.Added }).Count }
                continue
            }
            $left = @($after.Needed | Where-Object { $_.Present -eq $false })
            if ($left.Count) {
                foreach ($item in $left) { Write-Warn "Still missing: $($item.Path)" }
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
    $logs = Join-Path $env:ProgramData 'MOSE\Veeam-AvExclusions'
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    $transcript = $false
    $logFile = Join-Path $logs "Set-VeeamAvExclusions_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
    try { Start-Transcript -LiteralPath $logFile | Out-Null; $transcript = $true } catch { }
    $exitCode = 1
    try {
        $exitCode = @(Invoke-VeeamAvExclusions -LogFolder $logs)[-1]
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
