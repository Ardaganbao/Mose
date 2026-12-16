<#
.SYNOPSIS
    Installs winget (the Windows Package Manager), or updates it to its latest version.

.DESCRIPTION
    1. Says which winget this computer has, and asks GitHub (microsoft/winget-cli) for its latest version. When
       it is already here, nothing else is done.
    2. Downloads it (about 200 MB), with the packages it needs (VCLibs, Windows App Runtime: about 90 MB more)
       when they are missing here or when it is installed for every user, each with its progress, and checks
       each file against the SHA-256 that GitHub gives.
    3. Installs it: as administrator, for every user of this computer (provisioned, new users included) and for
       this one; otherwise for this Windows user only.
    4. Checks the winget now here.
    winget is part of App Installer, which the Microsoft Store also updates where the Store is used.

.PARAMETER Force
    Installs the latest version even when it is already here, e.g. to repair winget.

.PARAMETER Silent
    This script asks nothing anyway: -Silent only keeps its log from opening in Notepad at the end.

.NOTES
    Windows 10 1809 or Windows Server 2019 and later. Without administrator rights, for this Windows user only.
#>
[CmdletBinding()]
param(
    [switch]$Force,

    [switch]$Silent
)

$wingetRepository = 'https://github.com/microsoft/winget-cli'
$wingetBundleName = 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle'

function Write-Stage($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Info($msg) { Write-Host "[*] $msg" -ForegroundColor Gray }
function Write-Warn($msg) { Write-Host "[!] $msg" -ForegroundColor Yellow }
function Write-Ok($msg) { Write-Host "[ok] $msg" -ForegroundColor Green }

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MB' -f ($Bytes / 1MB) }
    return '{0:N0} KB' -f ($Bytes / 1KB)
}

function Test-Administrator {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# x64, arm64 or x86: the processor of Windows, also from a 32-bit PowerShell.
function Get-WingetArchitecture {
    $architecture = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    switch ($architecture) {
        'ARM64' { return 'arm64' }
        'x86' { return 'x86' }
        default { return 'x64' }
    }
}

# The version a winget.exe gives (v1.30.320), or $null when it does not run.
function Get-WingetVersion([string]$Path) {
    # A line on its error output must not stop it (Start.ps1 runs the tools with Stop).
    $ErrorActionPreference = 'Continue'
    try {
        $text = "$(& $Path --version 2>$null | Select-Object -First 1)"
        if ($text -match '(\d+\.\d+(\.\d+){0,2})') { return [version]$Matches[1] }
    }
    catch { }
    return $null
}

# The winget of this Windows user (its winget command); else the newest that runs of the ones installed for the
# other users or provisioned (the local system account, used by deployment tools, has none of its own).
function Find-Winget {
    $paths = New-Object System.Collections.Generic.List[string]
    $command = Get-Command -Name winget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { $paths.Add($command.Source) }

    $others = New-Object System.Collections.Generic.List[object]
    $packages = @()
    try { $packages += @(Get-AppxPackage -Name Microsoft.DesktopAppInstaller -ErrorAction Stop) } catch { }
    if (Test-Administrator) {
        try { $packages += @(Get-AppxPackage -AllUsers -Name Microsoft.DesktopAppInstaller -ErrorAction Stop) } catch { }
    }
    foreach ($package in $packages) {
        if ($package.InstallLocation) {
            $others.Add([pscustomobject]@{ Path = (Join-Path $package.InstallLocation 'winget.exe'); Version = [version]$package.Version })
        }
    }
    try {
        $pattern = Join-Path $env:ProgramFiles "WindowsApps\Microsoft.DesktopAppInstaller_*_$(Get-WingetArchitecture)__8wekyb3d8bbwe\winget.exe"
        foreach ($found in @(Resolve-Path -Path $pattern -ErrorAction SilentlyContinue)) {
            if ($found.ProviderPath -match 'DesktopAppInstaller_(\d+(\.\d+){1,3})_') {
                $others.Add([pscustomobject]@{ Path = $found.ProviderPath; Version = [version]$Matches[1] })
            }
        }
    }
    catch { }
    foreach ($other in @($others.ToArray() | Sort-Object Version -Descending)) { $paths.Add($other.Path) }

    foreach ($path in @($paths.ToArray() | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $version = Get-WingetVersion $path
        if ($version) { return [pscustomobject]@{ Path = $path; Version = $version } }
    }
    return $null
}

# A small text file of GitHub (a hash, the list of the packages winget needs).
function Get-WingetText([string]$Url) {
    $client = New-Object Net.WebClient
    $client.Headers['User-Agent'] = 'MOSE'
    try { return $client.DownloadString($Url) } finally { $client.Dispose() }
}

# winget's latest release on GitHub: its version and the addresses of its files. The API allows 60 requests an
# hour per network without a token: past that, the address of the latest release gives the version, and the
# files have fixed names (only the license, used to install it for every user, is then not known).
function Get-WingetRelease {
    $license = $null
    try {
        $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/microsoft/winget-cli/releases/latest' -Headers @{ 'User-Agent' = 'MOSE' } -UseBasicParsing -ErrorAction Stop
        $tag = "$($release.tag_name)"
        $licenseAsset = @($release.assets | Where-Object { $_.name -like '*_License1.xml' } | Select-Object -First 1)
        if ($licenseAsset.Count -gt 0) { $license = $licenseAsset[0].browser_download_url }
    }
    catch {
        Write-Info "GitHub's API did not answer ($($_.Exception.Message)): the page of the latest release is read instead."
        $request = [Net.HttpWebRequest]::Create("$wingetRepository/releases/latest")
        $request.Method = 'HEAD'
        $request.AllowAutoRedirect = $false
        $request.UserAgent = 'MOSE'
        $response = $request.GetResponse()
        try { $location = "$($response.Headers['Location'])" } finally { $response.Close() }
        if ($location -notmatch '/tag/([^/]+)$') { throw "GitHub did not give winget's latest version (it answered $location)." }
        $tag = $Matches[1]
    }
    if ($tag -notmatch '(\d+\.\d+(\.\d+){0,2})') { throw "winget's latest release has no version in its name: $tag." }
    $download = "$wingetRepository/releases/download/$tag"
    return [pscustomobject]@{
        Tag              = $tag
        Version          = [version]$Matches[1]
        Bundle           = "$download/$wingetBundleName"
        BundleHash       = "$download/Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.txt"
        Dependencies     = "$download/DesktopAppInstaller_Dependencies.zip"
        DependenciesHash = "$download/DesktopAppInstaller_Dependencies.txt"
        DependencyList   = "$download/DesktopAppInstaller_Dependencies.json"
        License          = $license
    }
}

# Downloads a file and shows its progress: a bar, and a line at each 25% for the Script Manager and the logs.
function Save-WingetFile([string]$Url, [string]$Path, [string]$Name) {
    # Start.ps1 hides the progress bars for its own downloads; this one shows its own.
    $ProgressPreference = 'Continue'
    $activity = "Downloading $Name"
    $request = [Net.HttpWebRequest]::Create($Url)
    $request.UserAgent = 'MOSE'
    $request.Timeout = 60000
    $request.ReadWriteTimeout = 120000
    $response = $request.GetResponse()
    $stream = $null
    $file = $null
    $start = Get-Date
    $done = [long]0
    $total = [long]$response.ContentLength
    try {
        $stream = $response.GetResponseStream()
        $file = [IO.File]::Create($Path)
        $buffer = New-Object byte[] 262144
        $shown = [datetime]::MinValue
        $nextLine = 25
        while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $file.Write($buffer, 0, $read)
            $done += $read
            $now = Get-Date
            if (($now - $shown).TotalMilliseconds -ge 250) {
                $shown = $now
                $speed = '{0:N1} MB/s' -f ($done / 1MB / [Math]::Max(($now - $start).TotalSeconds, 0.1))
                if ($total -gt 0) {
                    $percent = [int][Math]::Min(100, [Math]::Floor(100 * $done / $total))
                    Write-Progress -Activity $activity -Status "$percent% - $(Format-Size $done) of $(Format-Size $total), $speed" -PercentComplete $percent
                }
                else {
                    Write-Progress -Activity $activity -Status "$(Format-Size $done), $speed"
                }
            }
            if ($total -gt 0 -and $nextLine -lt 100 -and $done * 100 -ge $nextLine * $total) {
                Write-Info "$($Name): $nextLine% ($(Format-Size $done) of $(Format-Size $total))"
                $nextLine += 25
            }
        }
    }
    finally {
        if ($file) { $file.Dispose() }
        if ($stream) { $stream.Dispose() }
        $response.Close()
        Write-Progress -Activity $activity -Completed
    }
    if ($total -gt 0 -and $done -ne $total) {
        throw "The download of $Name stopped at $(Format-Size $done) of $(Format-Size $total)."
    }
    Write-Info "$($Name): $(Format-Size $done) downloaded in $([int]((Get-Date) - $start).TotalSeconds) s."
}

# Checks a downloaded file against the SHA-256 that GitHub gives next to it.
function Test-WingetFile([string]$Path, [string]$HashUrl) {
    $name = Split-Path -Leaf $Path
    $expected = ''
    try { $expected = "$(Get-WingetText $HashUrl)".Trim() } catch { }
    if ($expected -notmatch '^[0-9A-Fa-f]{64}$') {
        Write-Warn "GitHub gives no SHA-256 for $($name): not checked."
        return
    }
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    if ($actual -ne $expected) {
        throw "$name is not the file GitHub gives (SHA-256 $actual, expected $expected): run this again to download it again."
    }
    Write-Info "$($name): SHA-256 checked."
}

# The packages winget needs that this Windows user does not have, or has in an older version, from the list of
# the release. The list unreadable: all of them, to be sure.
function Get-MissingWingetDependency($Release, [string]$Architecture) {
    try {
        $list = Get-WingetText $Release.DependencyList | ConvertFrom-Json
    }
    catch {
        Write-Warn "The list of the packages winget needs could not be read ($($_.Exception.Message)): they are downloaded too."
        return @('(the list could not be read)')
    }
    $missing = @()
    foreach ($dependency in @($list.Dependencies)) {
        $installed = @()
        try { $installed = @(Get-AppxPackage -Name $dependency.Name -ErrorAction Stop | Where-Object { "$($_.Architecture)" -eq $Architecture }) } catch { }
        $newest = $installed | Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1
        if (-not $newest -or [version]$newest.Version -lt [version]$dependency.Version) {
            $missing += "$($dependency.Name) $($dependency.Version)"
        }
    }
    return $missing
}

# Unpacks the packages winget needs and returns the ones for this processor (the zip has a folder per processor).
function Expand-WingetDependency([string]$Zip, [string]$Folder, [string]$Architecture) {
    Expand-Archive -LiteralPath $Zip -DestinationPath $Folder -Force
    return @(Get-ChildItem -LiteralPath $Folder -Recurse -File |
            Where-Object { $_.Extension -in '.appx', '.msix' -and ($_.Directory.Name -eq $Architecture -or $_.BaseName -match "_$($Architecture)$") } |
            Sort-Object Name |
            Select-Object -ExpandProperty FullName)
}

# An error of Windows' app installation, with what it means for the ones met most.
function Get-AppxErrorText([string]$Message) {
    $known = [ordered]@{
        '80073D02' = 'winget or App Installer is in use: close them (and the Microsoft Store), then run this again.'
        '80073CF3' = 'a package winget needs is missing or in the way (VCLibs, Windows App Runtime): run this again as administrator, which installs them too.'
        '80073CFD' = 'this version of Windows cannot take it, or something it needs is missing.'
        '80073CFF' = 'a policy forbids installing apps from outside the Microsoft Store (sideloading turned off).'
        '80073D06' = 'a newer version is already installed.'
        '80070005' = 'access denied.'
    }
    foreach ($code in $known.Keys) {
        if ($Message -match "0x$code") { return "$Message -> $($known[$code])" }
    }
    return $Message
}

# The whole run; returns the exit code (0: winget is at its latest version).
function Install-Winget([switch]$Force) {
    $build = [Environment]::OSVersion.Version.Build
    if ($build -lt 17763) {
        Write-Warn "winget needs Windows 10 1809 or Windows Server 2019 or later; this Windows is build $build."
        return 1
    }
    $architecture = Get-WingetArchitecture
    $admin = Test-Administrator
    $system = [Security.Principal.WindowsIdentity]::GetCurrent().IsSystem

    Write-Stage 'winget on this computer'
    $current = Find-Winget
    if ($current) {
        Write-Info "winget $($current.Version) ($($current.Path))"
    }
    else {
        Write-Info 'winget is not installed for this Windows user (or does not run).'
    }
    $release = Get-WingetRelease
    Write-Info "Latest version on GitHub: $($release.Version)"
    if ($current -and $current.Version -ge $release.Version -and -not $Force) {
        Write-Ok "winget $($current.Version) is the latest version: nothing to do."
        return 0
    }
    if (-not $admin) {
        Write-Info 'Not run as administrator: for this Windows user only (as administrator, for every user of this computer).'
    }

    $folder = Join-Path ([IO.Path]::GetTempPath()) "MOSE-winget-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    try {
        Write-Stage "Downloading winget $($release.Version)"
        $bundle = Join-Path $folder $wingetBundleName
        Save-WingetFile $release.Bundle $bundle 'winget'
        Test-WingetFile $bundle $release.BundleHash

        # For every user, Windows wants the packages winget needs given with it; for this user, only the missing ones.
        $dependencies = @()
        $missing = @()
        if ($admin) {
            Write-Info 'With the packages winget needs, to install it for every user.'
        }
        else {
            $missing = @(Get-MissingWingetDependency $release $architecture)
            if ($missing.Count -gt 0) { Write-Info "Missing here: $($missing -join ', ')." }
        }
        if ($admin -or $missing.Count -gt 0) {
            $zip = Join-Path $folder 'DesktopAppInstaller_Dependencies.zip'
            Save-WingetFile $release.Dependencies $zip 'the packages winget needs'
            Test-WingetFile $zip $release.DependenciesHash
            $dependencies = @(Expand-WingetDependency $zip (Join-Path $folder 'dependencies') $architecture)
            if ($dependencies.Count -gt 0) {
                Write-Info "For $($architecture): $(($dependencies | ForEach-Object { Split-Path -Leaf $_ }) -join ', ')"
            }
            else {
                Write-Warn "The zip has no packages for $($architecture): winget is installed without them."
            }
        }
        $license = $null
        if ($admin -and $release.License) {
            $license = Join-Path $folder 'License1.xml'
            Save-WingetFile $release.License $license 'its license'
        }

        # Windows' installation shows its own progress bar.
        $ProgressPreference = 'Continue'
        $installed = $false
        if ($admin) {
            Write-Stage "Installing winget $($release.Version) for every user of this computer"
            $parameters = @{ Online = $true; PackagePath = $bundle }
            if ($dependencies.Count -gt 0) { $parameters.DependencyPackagePath = $dependencies }
            if ($license) { $parameters.LicensePath = $license } else { $parameters.SkipLicense = $true }
            try {
                Add-AppxProvisionedPackage @parameters -ErrorAction Stop | Out-Null
                Write-Ok 'Installed for every user of this computer (provisioned: new users have it too).'
                $installed = $true
            }
            catch {
                Write-Warn "It could not be installed for every user: $(Get-AppxErrorText $_.Exception.Message)"
            }
        }
        # The local system account (a deployment tool) has no apps of its own: provisioned only.
        if (-not $system) {
            Write-Stage "Installing winget $($release.Version) for $env:USERNAME"
            $parameters = @{ Path = $bundle; ForceApplicationShutdown = $true }
            if ($dependencies.Count -gt 0) { $parameters.DependencyPath = $dependencies }
            try {
                Add-AppxPackage @parameters -ErrorAction Stop
                $installed = $true
            }
            catch {
                Write-Warn "It could not be installed for $($env:USERNAME): $(Get-AppxErrorText $_.Exception.Message)"
            }
        }
        if (-not $installed) {
            return 1
        }
    }
    finally {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
    }

    Write-Stage 'Checking winget'
    $now = Find-Winget
    if ($now -and $now.Version -ge $release.Version) {
        Write-Ok "winget $($now.Version) is installed ($($now.Path))."
        return 0
    }
    if ($now) {
        Write-Warn "winget $($now.Version) still answers, not $($release.Version): sign out and in again (or restart), then check with: winget --version"
    }
    else {
        Write-Warn 'winget does not answer yet: open a new PowerShell window (or sign out and in again), then check with: winget --version'
    }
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
    $toolLog = Start-ToolLog 'Install-Winget'
    try {
        # GitHub requires TLS 1.2, which Windows PowerShell 5.1 may not use by default (as in Start.ps1).
        if ([int][Net.ServicePointManager]::SecurityProtocol -ne 0) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        }
        try {
            $exitCode = [int](@(Install-Winget -Force:$Force) | Select-Object -Last 1)
        }
        catch {
            Write-Warn "winget could not be installed: $($_.Exception.Message)"
            $exitCode = 1
        }
        exit $exitCode
    }
    catch {
        # Said in the log before it closes, then as before.
        Write-Host "[!] $($_.Exception.Message)" -ForegroundColor Yellow
        throw
    }
    finally {
        Stop-ToolLog $toolLog
    }
}
