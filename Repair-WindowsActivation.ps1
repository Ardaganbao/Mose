<#
.SYNOPSIS
    Windows activation and licences: what this computer has, why it is not activated, and its activation.

.DESCRIPTION
    1. The licence of Windows: its edition, its channel (retail, OEM, volume KMS or MAK, AVMA, evaluation), its
       status (activated, grace period, notification...) and the error that stopped its activation, explained; the
       last 5 characters of its key; the key stored in the firmware by the computer's maker (OEM) and its edition;
       the add-on licences (ESU); Office's licences.
    2. What can stop an activation: the licensing services, the clock (compared with Microsoft's), the KMS host
       (set, or found in DNS, and its port 1688), Microsoft's activation servers (port 443), the WinHTTP proxy, and
       the licensing errors of the last 7 days in Windows' events.
    3. What it can fix, asked first: a licensing service disabled (its normal start back), the key of the firmware
       when it fits this edition and is not the one installed, the KMS host given (-KmsServer), a product key given
       (-ProductKey) or typed (not shown, kept out of the logs), then the activation, online or with the KMS host.
    Its log: C:\ProgramData\MOSE\Repair-WindowsActivation.

.PARAMETER AnalyzeOnly
    Only the diagnosis: nothing is changed.

.PARAMETER ProductKey
    A product key (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX) to install, then activate: a MAK, a retail key, or the KMS
    client key of this edition. Given here, it is in the command line of the run: typed when the script asks for
    it, it is not shown and stays out of the logs.

.PARAMETER KmsServer
    The KMS host to activate with (kms01.contoso.local, or kms01:1688), set on this computer before the activation.
    auto: the setting is cleared, and the KMS host is found in DNS again (_vlmcs._tcp).

.PARAMETER Phone
    Phone activation, for a computer with no way to reach Microsoft's servers: it shows the Installation ID to read
    to Microsoft's automated activation line (slui.exe 4 gives the number for the country), and takes the Confirmation
    ID the line reads back, then deposits it. Microsoft returns the Confirmation ID; this script never computes it.
    With -ProductKey, the key is installed first. With -AnalyzeOnly, only the Installation ID is shown.

.PARAMETER Silent
    Asks nothing: fixes what it can as answering yes would (a licensing service started again, the firmware's key
    installed when it fits, the activation), never asks for a key. For the Script Manager's Silent tick box, a
    remote session or a scheduled task.

.NOTES
    Run as Administrator to change anything; the diagnosis works without it.
#>
[CmdletBinding()]
param(
    [switch]$AnalyzeOnly,

    [string]$ProductKey,

    [string]$KmsServer,

    [switch]$Phone,

    [switch]$Silent
)

function Write-Stage($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Info($msg) { Write-Host "[*] $msg" -ForegroundColor Gray }
function Write-Warn($msg) { Write-Host "[!] $msg" -ForegroundColor Yellow }
function Write-Ok($msg) { Write-Host "[ok] $msg" -ForegroundColor Green }

function Read-YesNo([string]$Prompt) {
    return "$(Read-Host -Prompt "$Prompt [y/N]")".Trim() -match '^(y|yes|o|oui)$'
}

# A question, or with -Silent the answer yes: whether to go on.
function Confirm-Fix([string]$Prompt) {
    if ($Silent) { return $true }
    return Read-YesNo $Prompt
}

$script:WindowsAppId = '55c92734-d682-4d71-983e-d6ec3f16059f'
$script:OfficeAppId = '0ff1ce15-a989-479d-af46-f275c6370663'

# What the licensing errors mean (Microsoft: "Windows activation error codes", "Troubleshoot KMS activation").
$script:ActivationErrors = @{
    '0xC004F074' = 'no KMS host could be reached: check the KMS host in DNS (_vlmcs._tcp) or give it with -KmsServer, its port 1688, and the clocks (4 hours apart at most)'
    '0xC004F038' = 'the KMS host does not count enough computers yet: it activates Windows clients from 25, servers from 5'
    '0xC004F039' = 'the KMS host is not enabled'
    '0xC004F041' = 'the KMS host is not activated itself'
    '0xC004F042' = 'this KMS host cannot activate this version of Windows: its host key (CSVLK) is older than this Windows'
    '0xC004F06C' = 'the clocks of this computer and of the KMS host are too far apart: correct the time'
    '0xC004C003' = "Microsoft's activation server blocked this product key"
    '0xC004C008' = "Microsoft's activation server refused this product key: it was used too many times, or on other computers"
    '0xC004C020' = 'this MAK has no activation left: get more for it from Microsoft (licensing portal)'
    '0xC004F009' = 'the grace period ended: activate it'
    '0xC004F00F' = 'the hardware changed too much since the activation: activate it again'
    '0xC004F014' = 'no product key is installed'
    '0xC004F012' = 'a value of the licensing store is missing: the store may be damaged'
    '0xC004F025' = 'access denied: run this as administrator'
    '0xC004F035' = 'this volume licence key needs a qualifying Windows (for a Windows client: an OEM licence in the firmware)'
    '0xC004F050' = 'this product key is not valid: a typo, or a key of another edition'
    '0xC004F051' = 'this product key is blocked'
    '0xC004F069' = 'this key does not fit this edition of Windows'
    '0xC004F210' = 'this key or digital licence is for another edition of Windows than the one installed'
    '0xC004F213' = 'no product key was found for this computer: the hardware changed, or its licence is for another edition'
    '0xC004E003' = 'the licensing service could not check a licence: often system files restored, or the clock'
    '0x803F7001' = 'this computer has no valid digital licence or key for this edition: install a key, or use the troubleshooter of Settings > Activation'
    '0x8004FE21' = 'this copy of Windows is not genuine'
    '0x8007232B' = 'no KMS host was found in DNS (_vlmcs._tcp): give it with -KmsServer, or install a MAK or retail key'
    '0x8007007B' = 'no KMS host was found: a volume licence key with no KMS host in DNS'
    '0x8007267C' = 'no DNS server is set on this computer'
    '0x80070005' = 'access denied: run this as administrator'
    '0x80072EE7' = "the activation server's name could not be resolved: DNS or Internet access"
    '0x80072EFD' = 'the activation server could not be reached: a firewall or a proxy'
    '0x80072F8F' = 'the secure connection failed: often the date and time of this computer are wrong'
    '0x4004F00C' = 'not activated yet: in its grace period'
    '0x4004F00D' = 'in its grace period after a hardware change'
}
function Get-ActivationErrorText([string]$Code) {
    $key = "$Code".ToUpperInvariant() -replace '^0X', '0x'
    if ($script:ActivationErrors.ContainsKey($key)) { return $script:ActivationErrors[$key] }
    return ''
}

# An HRESULT as 0xC004F074, whether it comes signed (Int32) or not (UInt32).
function Format-HResult($Value) { return '0x{0:X8}' -f ([int64]$Value -band [int64]4294967295) }

# The HRESULT of a failed licensing call: from the CIM error, else the code written in its message.
function Get-ErrorCode($ErrorRecord) {
    $exception = $ErrorRecord.Exception
    while ($exception) {
        try {
            $property = $exception.ErrorData.CimInstanceProperties['error_Code']
            if ($property -and $null -ne $property.Value) { return Format-HResult $property.Value }
        }
        catch { }
        if ("$($exception.Message)" -match '0x[0-9A-Fa-f]{8}') { return $Matches[0].ToUpperInvariant() -replace '^0X', '0x' }
        if ($exception -is [Runtime.InteropServices.COMException]) { return Format-HResult $exception.HResult }
        $exception = $exception.InnerException
    }
    return ''
}

function Format-Code([string]$Code) {
    $text = Get-ActivationErrorText $Code
    return "$Code$(if ($text) { ": $text" })"
}

# Why a licensing call failed: its code explained, else the error's own words.
function Format-Failure($ErrorRecord) {
    $code = Get-ErrorCode $ErrorRecord
    if ($code) { return Format-Code $code }
    return "$($ErrorRecord.Exception.Message)".Trim()
}

# The licence channel, from the product's description (VOLUME_KMSCLIENT channel) or its ProductKeyChannel.
function Get-Channel($Product) {
    $text = "$($Product.ProductKeyChannel) $($Product.Description)"
    switch -Regex ($text) {
        'VIRTUAL_MACHINE_ACTIVATION' { return 'AVMA (activated by its Hyper-V host)' }
        'TIMEBASED_EVAL|Eval' { return 'evaluation' }
        'KMSCLIENT|Volume:GVLK' { return 'volume, KMS client' }
        'VOLUME_MAK|Volume:MAK' { return 'volume, MAK' }
        'VOLUME_KMS\b|KMS_' { return 'volume, KMS host key' }
        'OEM_DM|OEM:DM' { return 'OEM (key in the firmware)' }
        'OEM_SLP|OEM:SLP' { return 'OEM (system locked)' }
        'OEM' { return 'OEM' }
        'RETAIL|Retail' { return 'retail' }
    }
    return 'unknown'
}

function Get-StatusText($Product) {
    switch ([int]$Product.LicenseStatus) {
        0 { return 'not activated (unlicensed)' }
        1 { return 'activated' }
        2 { return 'not activated: in its initial grace period' }
        3 { return 'not activated: in its grace period after a hardware change' }
        4 { return 'not genuine: in a grace period' }
        5 { return 'not activated: notification mode (reduced, with reminders)' }
        6 { return 'not activated: in an extended grace period' }
    }
    return "status $($Product.LicenseStatus)"
}

# The licences of an application with a key installed: Windows (and its add-ons, ESU) or Office.
function Get-LicenceProducts([string]$ApplicationId) {
    return @(Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ApplicationID='$ApplicationId' AND PartialProductKey IS NOT NULL" -ErrorAction SilentlyContinue)
}

function Get-LicensingService { return Get-CimInstance -ClassName SoftwareLicensingService -ErrorAction SilentlyContinue }

# The edition of a firmware key ("[4.0] Professional OEM:DM" -> Professional) and of this Windows (EditionID).
function Get-FirmwareEdition([string]$Description) {
    if ($Description -match '\]\s*(\S+)') { return $Matches[1] }
    return ''
}
function Get-WindowsEdition { return "$((Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).EditionID)" }

# The domain whose DNS can name the KMS host: the computer's domain, else its primary DNS suffix.
function Get-DnsDomain {
    $system = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($system -and $system.PartOfDomain -and $system.Domain) { return "$($system.Domain)" }
    $tcpip = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' -ErrorAction SilentlyContinue
    foreach ($name in 'NV Domain', 'Domain') { if ($tcpip -and "$($tcpip.$name)") { return "$($tcpip.$name)" } }
    return ''
}

# The KMS hosts DNS names for a domain (_vlmcs._tcp SRV records): Name, Port.
function Get-DnsKmsHosts([string]$Domain) {
    if (-not $Domain) { return @() }
    try {
        return @(Resolve-DnsName -Name "_vlmcs._tcp.$Domain" -Type SRV -ErrorAction Stop | Where-Object { $_.Type -eq 'SRV' } |
            ForEach-Object { [pscustomobject]@{ Name = "$($_.NameTarget)".TrimEnd('.'); Port = [int]$_.Port } })
    }
    catch { return @() }
}

function Test-TcpPort([string]$HostName, [int]$Port, [int]$TimeoutMs = 3000) {
    $client = New-Object Net.Sockets.TcpClient
    try { return ($client.ConnectAsync($HostName, $Port).Wait($TimeoutMs) -and $client.Connected) }
    catch { return $false }
    finally { $client.Dispose() }
}

# How far this computer's clock is from Microsoft's (the Date of Windows' own connectivity test page), in minutes;
# $null when it can't be read.
function Get-ClockOffset {
    try {
        $request = [Net.HttpWebRequest]::Create('http://www.msftconnecttest.com/connecttest.txt')
        $request.Method = 'GET'
        $request.Timeout = 5000
        $request.UserAgent = 'MOSE'
        $response = $request.GetResponse()
        try {
            $date = $response.Headers['Date']
            if (-not $date) { return $null }
            return ((Get-Date).ToUniversalTime() - [datetime]::Parse($date, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()).TotalMinutes
        }
        finally { $response.Close() }
    }
    catch { return $null }
}

# The WinHTTP proxy (netsh winhttp), which the licensing service uses: '' when there is none.
function Get-WinHttpProxyServer {
    $value = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Connections' -Name 'WinHttpSettings' -ErrorAction SilentlyContinue).WinHttpSettings
    if (-not $value -or $value.Length -lt 16) { return '' }
    $length = [BitConverter]::ToInt32($value, 12)
    if ($length -le 0 -or $value.Length -lt 16 + $length) { return '' }
    return [Text.Encoding]::ASCII.GetString($value, 16, $length)
}

# The licensing errors of the last days in Windows' events (Security-SPP): when, the event, its codes.
function Get-LicensingEvents([int]$Days = 7) {
    $events = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Microsoft-Windows-Security-SPP'; Level = 2, 3; StartTime = (Get-Date).AddDays(-$Days) } -MaxEvents 50 -ErrorAction SilentlyContinue)
    $seen = @{}
    foreach ($entry in $events) {
        $codes = @([regex]::Matches("$($entry.Message)", '0x[0-9A-Fa-f]{8}') | ForEach-Object { $_.Value.ToUpperInvariant() -replace '^0X', '0x' } | Select-Object -Unique)
        $key = "$($entry.Id) $($codes -join ',')"
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        [pscustomobject]@{
            Time  = $entry.TimeCreated
            Id    = $entry.Id
            Codes = $codes
            Text  = (@("$($entry.Message)" -split '\r?\n' | Where-Object { $_.Trim() }) | Select-Object -First 1)
        }
    }
}

# A product key typed, not shown: '' when nothing is typed.
function Read-ProductKey {
    $secure = Read-Host -AsSecureString -Prompt 'Product key to install (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX, not shown; Enter to skip)'
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
}

function ConvertTo-ProductKey([string]$Text) {
    $key = ($Text -replace '\s', '').ToUpperInvariant()
    if ($key -match '^[A-Z0-9]{25}$') { $key = ($key -split '(.{5})' | Where-Object { $_ }) -join '-' }
    if ($key -notmatch '^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$') { return '' }
    return $key
}

# Installs a product key: $true, or $false with why.
function Install-ProductKey([string]$Key) {
    try {
        $service = Get-LicensingService
        [void](Invoke-CimMethod -InputObject $service -MethodName InstallProductKey -Arguments @{ ProductKey = $Key } -ErrorAction Stop)
        [void](Invoke-CimMethod -InputObject $service -MethodName RefreshLicenseStatus -ErrorAction SilentlyContinue)
        Write-Ok "Key ...$($Key.Substring($Key.Length - 5)) installed."
        return $true
    }
    catch {
        Write-Warn "The key ...$($Key.Substring($Key.Length - 5)) could not be installed: $(Format-Failure $_)"
        return $false
    }
}

# Activates a licence (Windows, or an add-on such as ESU), online or with the KMS host: $true, or $false with why.
function Invoke-Activation($Product) {
    Write-Info "Activating $($Product.Name) (online, or with the KMS host: up to a minute)..."
    try {
        $result = Invoke-CimMethod -InputObject $Product -MethodName Activate -ErrorAction Stop
        if ($result -and $result.ReturnValue) { throw (Format-HResult $result.ReturnValue) }
        $service = Get-LicensingService
        if ($service) { [void](Invoke-CimMethod -InputObject $service -MethodName RefreshLicenseStatus -ErrorAction SilentlyContinue) }
        $after = Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ID='$($Product.ID)'" -ErrorAction SilentlyContinue
        if ($after -and [int]$after.LicenseStatus -eq 1) { Write-Ok "Activated: $($Product.Name)."; return $true }
        Write-Warn "Not activated: $($Product.Name) is $(if ($after) { Get-StatusText $after } else { 'in a state that could not be read' })$(if ($after -and $after.LicenseStatusReason) { ", $(Format-Code (Format-HResult $after.LicenseStatusReason))" })."
        return $false
    }
    catch {
        Write-Warn "Not activated: $(Format-Failure $_)"
        return $false
    }
}

# A licensing service disabled: its normal start back (sppsvc: automatic, delayed; the others: manual), and started.
function Repair-LicensingService([string]$Name) {
    $start = if ($Name -eq 'sppsvc') { 'delayed-auto' } else { 'demand' }
    $output = & (Join-Path $env:windir 'System32\sc.exe') config $Name "start=" $start 2>&1
    if ($LASTEXITCODE -ne 0) { Write-Warn "$Name could not be set back: $(@($output) -join ' ')"; return }
    try { Start-Service -Name $Name -ErrorAction Stop; Write-Ok "$Name set back to its normal start, and started." }
    catch { Write-Ok "$Name set back to its normal start (it starts when needed)." }
}

function Test-IsAdmin {
    return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-WindowsActivation {
    $isAdmin = Test-IsAdmin
    $findings = New-Object System.Collections.Generic.List[string]
    $key = ''
    if ($ProductKey) {
        $key = ConvertTo-ProductKey $ProductKey
        if (-not $key) { throw '-ProductKey: give a key as XXXXX-XXXXX-XXXXX-XXXXX-XXXXX.' }
    }

    # ---- 1. The licences ----
    Write-Stage 'Step 1: the licence of Windows'
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
    $current = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $edition = Get-WindowsEdition
    Write-Info "$($os.Caption) $($current.DisplayVersion), build $($current.CurrentBuild).$($current.UBR), edition $edition."
    $products = @(Get-LicenceProducts $script:WindowsAppId)
    $windows = @($products | Where-Object { -not $_.LicenseIsAddon }) | Select-Object -First 1
    $addons = @($products | Where-Object { $_.LicenseIsAddon })
    $service = Get-LicensingService
    $channel = ''
    if (-not $windows) {
        Write-Warn 'No product key is installed for Windows.'
        $findings.Add('No product key is installed for Windows: install one (-ProductKey, or typed when asked).')
    }
    else {
        $channel = Get-Channel $windows
        Write-Info "Licence: $($windows.Name)"
        Write-Info "Channel: $channel. Key: ...$($windows.PartialProductKey)."
        $status = Get-StatusText $windows
        $reason = if ($windows.LicenseStatusReason) { Format-HResult $windows.LicenseStatusReason } else { '' }
        if ([int]$windows.LicenseStatus -eq 1) {
            Write-Ok "Windows is activated$(if ($channel -match '^(retail|OEM)') { ' (with its key or a digital licence)' })."
            if ($channel -eq 'volume, KMS client' -and $windows.GracePeriodRemaining) {
                Write-Info "Its KMS activation lasts $([math]::Round($windows.GracePeriodRemaining / 1440)) more days, renewed by itself every $([math]::Round($windows.VLRenewalInterval / 1440)) days while the KMS host answers."
            }
        }
        else {
            Write-Warn "Windows is $status$(if ($windows.GracePeriodRemaining) { ", $([math]::Round($windows.GracePeriodRemaining / 1440)) day(s) left" })."
            if ($reason) { Write-Warn "Why: $(Format-Code $reason)" }
            $findings.Add("Windows is $status$(if ($reason) { " ($(Format-Code $reason))" }).")
        }
        if ($channel -eq 'evaluation') {
            $end = $windows.EvaluationEndDate
            if ($end -and $end.Year -gt 1601) { Write-Info "Evaluation until $($end.ToString('yyyy-MM-dd'))." }
            $findings.Add('An evaluation edition cannot be activated with a normal key: convert it first (DISM /Online /Get-TargetEditions, then DISM /Online /Set-Edition:<edition> /ProductKey:<key> /AcceptEula, restarts the computer).')
        }
    }

    # The key of the firmware (OEM): its edition, and whether it is the one installed.
    $firmwareKey = if ($service) { "$($service.OA3xOriginalProductKey)".Trim() } else { '' }
    $firmwareFits = $false
    if ($firmwareKey) {
        $firmwareEdition = Get-FirmwareEdition "$($service.OA3xOriginalProductKeyDescription)"
        $installedIsFirmware = $windows -and $firmwareKey.EndsWith($windows.PartialProductKey)
        $firmwareFits = $firmwareEdition -and $edition -and $firmwareEdition -eq $edition
        Write-Info "The firmware holds a key of the computer's maker: ...$($firmwareKey.Substring($firmwareKey.Length - 5)), $($service.OA3xOriginalProductKeyDescription)$(if ($installedIsFirmware) { ': the one installed' })."
        if ($firmwareEdition -and $edition -and -not $firmwareFits) {
            Write-Warn "That key is for $firmwareEdition, and this Windows is $edition$(if ($firmwareEdition -eq 'Core') { ' (Core is Home)' }): it cannot activate this edition."
        }
    }
    else { Write-Info 'No key in the firmware.' }

    foreach ($addon in $addons) {
        $text = "Add-on: $($addon.Name), key ...$($addon.PartialProductKey): $(Get-StatusText $addon)"
        if ([int]$addon.LicenseStatus -eq 1) { Write-Ok $text } else { Write-Warn $text; $findings.Add("$($addon.Name) is $(Get-StatusText $addon).") }
    }

    $office = @(Get-LicenceProducts $script:OfficeAppId)
    $clickToRun = "$((Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue).ProductReleaseIds)"
    foreach ($product in $office) {
        $text = "Office: $($product.Name), $(Get-Channel $product), key ...$($product.PartialProductKey): $(Get-StatusText $product)"
        if ([int]$product.LicenseStatus -eq 1) { Write-Info $text }
        # The licence Microsoft 365 apps install, unused: they are activated by the account signed in.
        elseif ("$($product.Name)" -match '_Grace' -and $clickToRun -match 'O365|M365') { Write-Info "$text (the grace licence Microsoft 365 apps install: they are activated by signing in, so it stays so)" }
        else { Write-Warn $text }
    }
    if ($clickToRun) { Write-Info "Office (Click-to-Run): $clickToRun$(if ($clickToRun -match 'O365|M365') { ', activated by signing in with a licensed Microsoft 365 account' })." }

    # ---- 2. What can stop an activation ----
    Write-Stage 'Step 2: what can stop an activation'
    $disabled = @()
    foreach ($name in 'sppsvc', 'ClipSVC', 'LicenseManager', 'wlidsvc') {
        $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
        if (-not $svc) { continue }
        if ("$($svc.StartType)" -eq 'Disabled') {
            $disabled += $name
            Write-Warn "The service $name ($($svc.DisplayName)) is disabled."
        }
    }
    if ($disabled.Count) { $findings.Add("Licensing service(s) disabled: $($disabled -join ', ').") }
    else { Write-Ok 'The licensing services are not disabled.' }

    $offset = Get-ClockOffset
    if ($null -eq $offset) { Write-Info "The clock could not be compared with Microsoft's (no Internet?)." }
    elseif ([math]::Abs($offset) -gt 5) {
        Write-Warn "The clock is $([math]::Round([math]::Abs($offset))) minutes $(if ($offset -gt 0) { 'ahead' } else { 'behind' }): activation can fail (secure connections, KMS)."
        $findings.Add("The clock is $([math]::Round([math]::Abs($offset))) minutes off: correct it (w32tm /resync, or the domain's time source).")
    }
    else { Write-Ok "The clock is right (within $([math]::Ceiling([math]::Abs($offset))) minute(s) of Microsoft's)." }

    $proxy = Get-WinHttpProxyServer
    if ($proxy) { Write-Info "WinHTTP proxy: $proxy (the licensing service goes through it)." }

    $kmsHosts = @()
    $domain = Get-DnsDomain
    $setKms = if ($windows -and "$($windows.KeyManagementServiceMachine)") { "$($windows.KeyManagementServiceMachine)" } elseif ($service -and "$($service.KeyManagementServiceMachine)") { "$($service.KeyManagementServiceMachine)" } else { '' }
    $setPort = if ($windows -and $windows.KeyManagementServicePort) { [int]$windows.KeyManagementServicePort } elseif ($service -and $service.KeyManagementServicePort) { [int]$service.KeyManagementServicePort } else { 1688 }
    if ($setKms) { $kmsHosts += [pscustomobject]@{ Name = $setKms; Port = $setPort; From = 'set on this computer' } }
    $kmsHosts += @(Get-DnsKmsHosts $domain | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Port = $_.Port; From = "DNS of $domain" } })
    if ($windows -and "$($windows.DiscoveredKeyManagementServiceMachineName)") { Write-Info "Last KMS host used: $($windows.DiscoveredKeyManagementServiceMachineName):$($windows.DiscoveredKeyManagementServiceMachinePort)." }
    if ($channel -eq 'volume, KMS client' -or $kmsHosts.Count) {
        if (-not $kmsHosts.Count) {
            Write-Warn "No KMS host is set, and none is in DNS$(if ($domain) { " (_vlmcs._tcp.$domain)" } else { ' (this computer has no domain)' })."
            if ($channel -eq 'volume, KMS client') { $findings.Add('No KMS host found: give it with -KmsServer, or install a MAK or retail key.') }
        }
        foreach ($kms in $kmsHosts) {
            if (Test-TcpPort $kms.Name $kms.Port) { Write-Ok "KMS host $($kms.Name):$($kms.Port) ($($kms.From)) answers." }
            else {
                Write-Warn "KMS host $($kms.Name):$($kms.Port) ($($kms.From)) does not answer on port $($kms.Port)."
                if ($channel -eq 'volume, KMS client') { $findings.Add("The KMS host $($kms.Name):$($kms.Port) does not answer: its service, a firewall, or its name.") }
            }
        }
        if ($channel -and $channel -ne 'volume, KMS client' -and $kmsHosts.Count -and [int]$windows.LicenseStatus -ne 1) {
            $findings.Add("A KMS host is there, and this Windows has a $channel key: to activate with it, install the KMS client key of this edition (Microsoft's list: https://learn.microsoft.com/windows-server/get-started/kms-client-activation-keys) with -ProductKey.")
        }
    }
    if ($channel -ne 'volume, KMS client') {
        $servers = 'activation-v2.sls.microsoft.com', 'validation-v2.sls.microsoft.com', 'licensing.mp.microsoft.com', 'login.live.com'
        $closed = @($servers | Where-Object { -not (Test-TcpPort $_ 443) })
        if ($closed.Count) {
            Write-Warn "Microsoft's activation servers not reached on port 443: $($closed -join ', ')$(if ($proxy) { " (through the proxy $proxy?)" })."
            $findings.Add("Microsoft's activation servers are not reached ($($closed -join ', ')): firewall, proxy or DNS.")
        }
        else { Write-Ok "Microsoft's activation servers are reached (port 443)." }
    }
    if ($channel -like 'AVMA*') {
        $kvp = Get-Service -Name 'vmickvpexchange' -ErrorAction SilentlyContinue
        if (-not $kvp -or "$($kvp.Status)" -ne 'Running') { $findings.Add('AVMA needs the Hyper-V Data Exchange service (vmickvpexchange) running here, and an activated Datacenter Hyper-V host.') }
    }

    $events = @(Get-LicensingEvents)
    if ($events.Count) {
        Write-Info "Licensing errors and warnings of the last 7 days ($($events.Count) different, the last 8):"
        foreach ($entry in @($events | Select-Object -First 8)) {
            $explained = @($entry.Codes | Where-Object { Get-ActivationErrorText $_ } | ForEach-Object { Format-Code $_ })
            Write-Host "    $($entry.Time.ToString('yyyy-MM-dd HH:mm')) event $($entry.Id): $($entry.Text)$(if ($explained) { " -> $($explained -join '; ')" })"
        }
    }
    else { Write-Ok 'No licensing error in the last 7 days.' }

    # ---- 3. The fixes ----
    $activated = $windows -and [int]$windows.LicenseStatus -eq 1
    $addonsToActivate = @($addons | Where-Object { [int]$_.LicenseStatus -ne 1 })
    if ($activated -and -not $key -and -not $KmsServer -and -not $addonsToActivate.Count -and -not $disabled.Count) {
        Write-Stage 'Summary'
        Write-Ok 'Windows is activated: nothing to do.'
        return 0
    }
    if ($AnalyzeOnly) {
        Write-Stage 'Summary'
        foreach ($finding in $findings) { Write-Warn $finding }
        Write-Info 'Nothing was changed (-AnalyzeOnly).'
        return $(if ($activated) { 0 } else { 1 })
    }
    if (-not $isAdmin) {
        Write-Stage 'Summary'
        foreach ($finding in $findings) { Write-Warn $finding }
        Write-Warn 'Run this as administrator to fix it.'
        return 1
    }

    Write-Stage 'Step 3: the fixes'
    foreach ($name in $disabled) {
        if (Confirm-Fix "Set the service $name back to its normal start, and start it?") { Repair-LicensingService $name }
    }
    if ($KmsServer) {
        try {
            if ($KmsServer -eq 'auto') {
                [void](Invoke-CimMethod -InputObject $service -MethodName ClearKeyManagementServiceMachine -ErrorAction Stop)
                [void](Invoke-CimMethod -InputObject $service -MethodName ClearKeyManagementServicePort -ErrorAction Stop)
                Write-Ok 'KMS host setting cleared: it is found in DNS again.'
            }
            else {
                $kmsName = $KmsServer
                $kmsPort = 1688
                if ($KmsServer -match '^(?<name>[^:\[\]]+):(?<port>\d+)$') { $kmsName = $Matches['name']; $kmsPort = [int]$Matches['port'] }
                [void](Invoke-CimMethod -InputObject $service -MethodName SetKeyManagementServiceMachine -Arguments @{ MachineName = $kmsName } -ErrorAction Stop)
                [void](Invoke-CimMethod -InputObject $service -MethodName SetKeyManagementServicePort -Arguments @{ PortNumber = [uint32]$kmsPort } -ErrorAction Stop)
                Write-Ok "KMS host set: $($kmsName):$kmsPort$(if (-not (Test-TcpPort $kmsName $kmsPort)) { ' (it does not answer now)' })."
            }
        }
        catch { Write-Warn "The KMS host could not be set: $(Format-Failure $_)" }
    }

    # The key given, else the firmware's when it fits this edition and is not the one installed; then the activation;
    # when it fails, a key typed (not with -Silent).
    if (-not $key -and -not $activated -and $firmwareKey -and $firmwareFits -and -not ($windows -and $firmwareKey.EndsWith($windows.PartialProductKey))) {
        if (Confirm-Fix "Install the key of the firmware (...$($firmwareKey.Substring($firmwareKey.Length - 5)), $edition), then activate?") { $key = $firmwareKey }
    }
    $tried = $false
    for ($round = 1; $round -le 2; $round++) {
        if ($key) {
            $installed = Install-ProductKey $key
            $key = ''
            $windows = @(Get-LicenceProducts $script:WindowsAppId | Where-Object { -not $_.LicenseIsAddon }) | Select-Object -First 1
            $activated = $windows -and [int]$windows.LicenseStatus -eq 1
            if ($installed -and $windows -and -not $activated) { $activated = Invoke-Activation $windows; $tried = $true }
        }
        elseif ($windows -and -not $activated -and -not $tried) {
            if ($KmsServer -or (Confirm-Fix "Activate Windows now ($(Get-Channel $windows), key ...$($windows.PartialProductKey))?")) { $activated = Invoke-Activation $windows }
            $tried = $true
        }
        if ($activated -or $Silent -or $round -eq 2) { break }
        # Not activated: another key, typed.
        $typed = Read-ProductKey
        if (-not $typed) { break }
        $key = ConvertTo-ProductKey $typed
        if (-not $key) { Write-Warn 'That is not a product key (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX): none installed.'; break }
    }
    foreach ($addon in $addonsToActivate) {
        if (Confirm-Fix "Activate $($addon.Name) now?") { [void](Invoke-Activation $addon) }
    }

    Write-Stage 'Summary'
    $windows = @(Get-LicenceProducts $script:WindowsAppId | Where-Object { -not $_.LicenseIsAddon }) | Select-Object -First 1
    if ($windows -and [int]$windows.LicenseStatus -eq 1) {
        Write-Ok "Windows is activated ($(Get-Channel $windows), key ...$($windows.PartialProductKey))."
        return 0
    }
    foreach ($finding in $findings) { Write-Warn $finding }
    if ($windows -and (Get-Channel $windows) -match '^(retail|OEM)' -and "$($os.ProductType)" -eq '1') {
        Write-Info 'A digital licence (Windows 10 and 11): Settings > System > Activation > Troubleshoot, signed in with the Microsoft account it is linked to.'
    }
    Write-Warn "Windows is not activated: $(if ($windows) { Get-StatusText $windows } else { 'no key installed' })."
    return 1
}

# Digits grouped (001234...: 001-234-...), for reading an Installation ID over the phone.
function Format-DigitGroups([string]$Digits, [int]$Group = 6) {
    $parts = @()
    for ($i = 0; $i -lt $Digits.Length; $i += $Group) {
        $parts += $Digits.Substring($i, [Math]::Min($Group, $Digits.Length - $i))
    }
    return $parts -join '-'
}

# The Confirmation ID Microsoft's activation line reads back, typed (48 digits in 8 groups of 6; spaces and dashes
# ignored). '' when nothing is typed, or it is not 48 digits after three tries.
function Read-ConfirmationId {
    for ($try = 1; $try -le 3; $try++) {
        $typed = "$(Read-Host -Prompt 'Confirmation ID from Microsoft (48 digits; Enter to stop)')".Trim()
        if (-not $typed) { return '' }
        $digits = $typed -replace '\D', ''
        if ($digits.Length -eq 48) { return $digits }
        Write-Warn "That is $($digits.Length) digit(s); the Confirmation ID is 48 digits, in 8 groups of 6."
    }
    return ''
}

# Phone activation: the Installation ID is read to Microsoft's automated line, which reads back a Confirmation ID;
# this deposits that ID (DepositOfflineConfirmationId). Microsoft returns the Confirmation ID: this never computes it,
# so it activates only what Microsoft's line confirms. For a computer that cannot reach Microsoft's servers.
function Invoke-PhoneActivation {
    if (-not (Test-IsAdmin)) { Write-Warn 'Run this as administrator for phone activation.'; return 1 }

    if ($ProductKey) {
        $key = ConvertTo-ProductKey $ProductKey
        if (-not $key) { Write-Warn '-ProductKey: give a key as XXXXX-XXXXX-XXXXX-XXXXX-XXXXX.'; return 1 }
        if (-not (Install-ProductKey $key)) { return 1 }
    }

    Write-Stage 'Phone activation of Windows'
    $windows = @(Get-LicenceProducts $script:WindowsAppId | Where-Object { -not $_.LicenseIsAddon }) | Select-Object -First 1
    if (-not $windows) {
        Write-Warn 'No product key is installed for Windows: install one first (-ProductKey, a retail or MAK key), then phone activation.'
        return 1
    }
    Write-Info "Licence: $($windows.Name), $(Get-Channel $windows), key ...$($windows.PartialProductKey)."
    if ([int]$windows.LicenseStatus -eq 1) {
        Write-Ok 'Windows is already activated: phone activation is not needed.'
        return 0
    }

    $installationId = "$($windows.OfflineInstallationId)".Trim()
    if (-not $installationId) {
        Write-Warn 'This product gives no Installation ID for phone activation: a KMS client key activates against a KMS host, not by phone. Install a retail or MAK key with -ProductKey for phone activation.'
        return 1
    }

    Write-Info "Call Microsoft's automated activation line, read it the Installation ID below, and it reads back a Confirmation ID."
    Write-Info "The number for this country: run  slui.exe 4  (it opens the phone activation wizard and shows the number), or ask Microsoft Volume Licensing support."
    Write-Host ""
    Write-Host "    Installation ID (read this to Microsoft):" -ForegroundColor White
    Write-Host "    $(Format-DigitGroups $installationId)" -ForegroundColor White
    Write-Host ""

    if ($AnalyzeOnly) {
        Write-Info "Run without -AnalyzeOnly to enter the Confirmation ID Microsoft reads back. Or enter it by hand:  slmgr.vbs /atp <ConfirmationID>"
        return $(if ([int]$windows.LicenseStatus -eq 1) { 0 } else { 1 })
    }
    if ($Silent) {
        Write-Warn 'Phone activation needs someone to call Microsoft: it cannot run with -Silent. The Installation ID is above.'
        return 1
    }

    if (Read-YesNo 'Open the Windows phone activation wizard (slui.exe 4) to get the number, or to enter the Confirmation ID there instead?') {
        try { Start-Process -FilePath (Join-Path $env:windir 'System32\slui.exe') -ArgumentList '4' } catch { Write-Warn "slui.exe could not be opened: $($_.Exception.Message)" }
        Write-Info 'The wizard is open: follow it there, or enter the Confirmation ID here once Microsoft gives it.'
    }

    $confirmation = Read-ConfirmationId
    if (-not $confirmation) {
        Write-Info "No Confirmation ID entered. When Microsoft gives it, run this again, or enter it by hand:  slmgr.vbs /atp <ConfirmationID>"
        Write-Info "The Installation ID (also  slmgr.vbs /dti ):  $installationId"
        return 1
    }

    Write-Info "Depositing the Confirmation ID $(Format-DigitGroups $confirmation)..."
    try {
        [void](Invoke-CimMethod -InputObject $windows -MethodName DepositOfflineConfirmationId -Arguments @{ InstallationId = $installationId; ConfirmationId = $confirmation } -ErrorAction Stop)
        $service = Get-LicensingService
        if ($service) { [void](Invoke-CimMethod -InputObject $service -MethodName RefreshLicenseStatus -ErrorAction SilentlyContinue) }
    }
    catch {
        Write-Warn "The Confirmation ID was not accepted: $(Format-Failure $_). Check that you read Microsoft the right Installation ID, and typed the Confirmation ID it gave back for it."
        return 1
    }

    $after = @(Get-LicenceProducts $script:WindowsAppId | Where-Object { -not $_.LicenseIsAddon }) | Select-Object -First 1
    if ($after -and [int]$after.LicenseStatus -eq 1) {
        Write-Ok "Windows is activated ($(Get-Channel $after), key ...$($after.PartialProductKey))."
        return 0
    }
    Write-Warn "The Confirmation ID was deposited, but Windows is $(if ($after) { Get-StatusText $after } else { 'in a state that could not be read' })."
    return 1
}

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

if ($MyInvocation.InvocationName -ne '.') {
    $toolLog = Start-ToolLog 'Repair-WindowsActivation'
    $exitCode = 1
    try {
        $ErrorActionPreference = 'Stop'
        $exitCode = if ($Phone) { @(Invoke-PhoneActivation)[-1] } else { @(Invoke-WindowsActivation)[-1] }
    }
    catch {
        # Said in the log before it closes.
        Write-Host "[!] $($_.Exception.Message)" -ForegroundColor Yellow
        $exitCode = 1
    }
    finally {
        Stop-ToolLog $toolLog
    }
    exit $exitCode
}
