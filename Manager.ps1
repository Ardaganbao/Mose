[CmdletBinding()]
param(
    # Ticks Debug log: the reports started here also write their debug log (Start.ps1 -Gui -DebugLog).
    [switch]$DebugLog
)

Set-StrictMode -Version Latest

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$ConfigPath = Join-Path $PSScriptRoot "updater.config.json"
# On/off state is per computer, so it is kept out of the repository (see .gitignore).
$StatePath = Join-Path $PSScriptRoot "scripts.local.json"
$PowerShellPath = (Get-Process -Id $PID).Path

$script:Queue = New-Object System.Collections.Queue
$script:Current = $null
$script:Log = ""
$script:Shown = ""
$script:Loading = $false

# A script runs unless it was unchecked on this computer.
function Get-TurnedOffScripts {
    if (-not (Test-Path $StatePath)) {
        return @()
    }

    return @((Get-Content -Path $StatePath -Raw | ConvertFrom-Json).PSObject.Properties |
        Where-Object { -not $_.Value } |
        ForEach-Object { $_.Name })
}

function Save-ScriptState {
    $state = [ordered]@{}
    foreach ($item in $list.Items) {
        if ($item.Tag -ne "Tool") {
            $state[$item.Text] = $item.Checked
        }
    }

    $state | ConvertTo-Json | Set-Content -Path $StatePath -Encoding utf8
}

function Import-ScriptList {
    $config = Get-Content -Path $ConfigPath -Raw | ConvertFrom-Json
    $turnedOff = Get-TurnedOffScripts

    $script:Loading = $true
    $list.Items.Clear()

    foreach ($name in $config.Scripts) {
        $item = New-Object System.Windows.Forms.ListViewItem($name)
        $item.SubItems.Add("") | Out-Null
        $item.SubItems.Add("") | Out-Null
        $item.Checked = $turnedOff -notcontains $name
        $item.Group = $list.Groups["Scripts"]
        $list.Items.Add($item) | Out-Null
    }

    # Tools only run when started from this window, never with Start.ps1: they stay unchecked. One not on this
    # computer yet is downloaded the first time it is started, which its status says.
    if ($config.PSObject.Properties["Tools"]) {
        foreach ($name in $config.Tools) {
            $item = New-Object System.Windows.Forms.ListViewItem($name)
            $toolFile = $name -replace '^(.+?\.ps1)\s+.*$', '$1'
            $item.SubItems.Add($(if (Test-Path -LiteralPath (Join-Path $PSScriptRoot $toolFile) -PathType Leaf) { "" } else { "Downloaded when started" })) | Out-Null
            $item.SubItems.Add("") | Out-Null
            $item.Tag = "Tool"
            $item.Group = $list.Groups["Tools"]
            $list.Items.Add($item) | Out-Null
        }
    }

    $script:Loading = $false
}

function Set-ItemStatus {
    param(
        [object]$Item,
        [string]$Status,
        [string]$LastRun
    )

    if (-not $Item) {
        return
    }

    $Item.SubItems[1].Text = $Status
    if ($LastRun) {
        $Item.SubItems[2].Text = $LastRun
    }
}

function Show-Output {
    param(
        [string]$Text
    )

    if ($Text -eq $script:Shown) {
        return
    }

    $script:Shown = $Text
    $output.Text = $Text
    $output.SelectionStart = $output.TextLength
    $output.ScrollToCaret()
}

function Read-JobOutput {
    param(
        [hashtable]$Job
    )

    # The script is still writing to the file, so open it with shared access.
    try {
        $stream = New-Object System.IO.FileStream($Job.OutFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $reader = New-Object System.IO.StreamReader($stream, $true)
        try {
            return $reader.ReadToEnd()
        }
        finally {
            $reader.Dispose()
        }
    }
    catch {
        return ""
    }
}

function Add-Job {
    param(
        [string]$Label,
        [string]$Path,
        [string]$Arguments = "",
        [object]$Item,
        [switch]$ReloadList,
        [switch]$Hidden,
        # An item of the list to start once this job ended well (a tool whose scripts this job downloads).
        [object]$ThenStart
    )

    $script:Queue.Enqueue(@{ Label = $Label; Path = $Path; Arguments = $Arguments; Item = $Item; ReloadList = [bool]$ReloadList; Hidden = [bool]$Hidden; ThenStart = $ThenStart })
    Set-ItemStatus -Item $Item -Status "Waiting..."
    Start-NextJob
}

# Put before each script run here. A script that keeps its own transcript has its Write-Host lines and its errors
# written there as it writes them; shown again through the console host, they were written there a second time. So
# its window gets them from the console itself (in their colors), and the file this window shows gets them as before.
$script:RunnerHelpers = @'
$script:MoseNoNative = $false
function Write-MoseConsole([string]$Text, $Foreground, $Background) {
    $colors = $null
    try {
        $colors = [Console]::ForegroundColor, [Console]::BackgroundColor
        if ($null -ne $Foreground) { [Console]::ForegroundColor = $Foreground }
        if ($null -ne $Background) { [Console]::BackgroundColor = $Background }
        $written = 0
        if (-not $script:MoseNoNative -and -not ('Mose.NativeConsole' -as [type])) {
            try {
                Add-Type -Namespace Mose -Name NativeConsole -MemberDefinition ('[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int handle);' +
                    '[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool WriteConsoleW(IntPtr console, string text, int length, out int written, IntPtr reserved);')
            }
            catch { $script:MoseNoNative = $true }
        }
        if ($script:MoseNoNative -or -not [Mose.NativeConsole]::WriteConsoleW([Mose.NativeConsole]::GetStdHandle(-11), $Text, $Text.Length, [ref]$written, [IntPtr]::Zero)) {
            [Console]::Write($Text)
        }
    }
    catch { [Console]::Write($Text) }
    finally {
        if ($colors) { try { [Console]::ForegroundColor = $colors[0]; [Console]::BackgroundColor = $colors[1] } catch { } }
    }
}

filter Show-MoseRecord {
    if ($_ -is [System.Management.Automation.InformationRecord] -and $_.Tags -contains 'PSHOST') {
        $message = $_.MessageData
        if ($message -is [System.Management.Automation.HostInformationMessage]) {
            Write-MoseConsole ("$($message.Message)" + $(if ($message.NoNewLine) { '' } else { "`r`n" })) $message.ForegroundColor $message.BackgroundColor
        }
        else { Write-MoseConsole "$message`r`n" $null $null }
    }
    elseif ($_ -is [System.Management.Automation.ErrorRecord]) {
        $color = $null
        try { $color = $Host.PrivateData.ErrorForegroundColor } catch { }
        if ($null -eq $color) { $color = [ConsoleColor]::Red }
        Write-MoseConsole ((($_ | Out-String) -replace '\s+$', '') + "`r`n") $color $null
    }
    else { $_ }
}
'@

function Start-NextJob {
    if ($script:Current -or $script:Queue.Count -eq 0) {
        return
    }

    $job = $script:Queue.Dequeue()

    if (-not (Test-Path $job.Path)) {
        $script:Log += "=== $($job.Label)`r`nFile not found: $($job.Path)`r`n`r`n"
        Set-ItemStatus -Item $job.Item -Status "File not found"
        Show-Output $script:Log
        Start-NextJob
        return
    }

    # Run in a new PowerShell process; *>&1 | Tee-Object shows every stream, including Write-Host,
    # in its window and copies it to the file shown here (Show-MoseRecord: see $script:RunnerHelpers).
    # It runs from a file of its own, not an encoded command (-EncodedCommand), which security software often refuses.
    $job.OutFile = [System.IO.Path]::GetTempFileName()
    $job.RunnerFile = Join-Path ([System.IO.Path]::GetTempPath()) "MOSE-run-$([guid]::NewGuid().ToString('N')).ps1"
    $scriptPath = $job.Path -replace "'", "''"
    $outFile = $job.OutFile -replace "'", "''"
    $title = $job.Label -replace "'", "''"
    $command = $script:RunnerHelpers + @"

`$Host.UI.RawUI.WindowTitle = '$title'
`$code = 0
try { & '$scriptPath' $($job.Arguments) *>&1 | Tee-Object -FilePath '$outFile' | Show-MoseRecord; if (`$LASTEXITCODE) { `$code = `$LASTEXITCODE } }
catch { `$_ *>> '$outFile'; `$code = 1 }
exit `$code
"@

    # With a byte order mark, so that Windows PowerShell reads a path with accents right.
    [System.IO.File]::WriteAllText($job.RunnerFile, $command, (New-Object System.Text.UTF8Encoding($true)))

    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $PowerShellPath
    $info.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$($job.RunnerFile)`""
    if ($job.Hidden) {
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
    }
    else {
        # Reports ask for the vault password and any credential not yet saved, so they get
        # their own window (ShellExecute) instead of sharing the console that started this one.
        $info.UseShellExecute = $true
    }

    $job.Started = Get-Date
    try {
        $job.Process = [System.Diagnostics.Process]::Start($info)
    }
    catch {
        # Refused, e.g. by security software ("Access is denied"): said here, and the next job goes on.
        $why = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        $script:Log += "=== $($job.Label)`r`nPowerShell could not be started: $why`r`n`r`n"
        Set-ItemStatus -Item $job.Item -Status "Not started"
        Remove-Item -LiteralPath $job.OutFile, $job.RunnerFile -Force -ErrorAction SilentlyContinue
        Show-Output $script:Log
        Start-NextJob
        return
    }
    $script:Current = $job
    $script:Log += "=== $($job.Label)  ($($job.Started.ToString('HH:mm:ss')))`r`n"
    Set-ItemStatus -Item $job.Item -Status "Running..."
}

# ---- The MOSE icon, and the desktop shortcut ----

# The icon drawn at one size: the onIT navy square, a white M, a teal line under it.
function New-MoseIconImage([int]$Size) {
    $bitmap = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $graphics.Clear([System.Drawing.Color]::Transparent)
        $last = $Size - 1
        $diameter = [Math]::Max(4, [int]($Size * 0.36))
        $shape = New-Object System.Drawing.Drawing2D.GraphicsPath
        $shape.AddArc(0, 0, $diameter, $diameter, 180, 90)
        $shape.AddArc($last - $diameter, 0, $diameter, $diameter, 270, 90)
        $shape.AddArc($last - $diameter, $last - $diameter, $diameter, $diameter, 0, 90)
        $shape.AddArc(0, $last - $diameter, $diameter, $diameter, 90, 90)
        $shape.CloseFigure()
        $navy = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(26, 43, 73))
        $teal = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(0, 190, 190))
        $graphics.FillPath($navy, $shape)
        $line = [Math]::Max(1, [int][Math]::Round($Size * 0.09))
        $graphics.FillRectangle($teal, [int][Math]::Round($Size * 0.2), [int][Math]::Round($Size * 0.8) - $line, [int][Math]::Round($Size * 0.6), $line)
        $font = New-Object System.Drawing.Font("Segoe UI", [single]($Size * 0.58), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
        $format = New-Object System.Drawing.StringFormat
        $format.Alignment = [System.Drawing.StringAlignment]::Center
        $format.LineAlignment = [System.Drawing.StringAlignment]::Center
        $area = New-Object System.Drawing.RectangleF(0, [single](-$Size * 0.04), [single]$Size, [single]($Size * 0.8))
        $graphics.DrawString("M", $font, [System.Drawing.Brushes]::White, $area, $format)
        $font.Dispose(); $format.Dispose(); $navy.Dispose(); $teal.Dispose(); $shape.Dispose()
    }
    finally {
        $graphics.Dispose()
    }
    return $bitmap
}

# One image of an .ico file: a 32-bit bitmap (BGRA rows from the bottom, the height doubled for the mask) and its
# mask, empty, as the alpha channel says what shows.
function ConvertTo-IconFrame([System.Drawing.Bitmap]$Bitmap) {
    $size = $Bitmap.Width
    $data = $Bitmap.LockBits((New-Object System.Drawing.Rectangle(0, 0, $size, $size)), [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
        $stride = $data.Stride
        $pixels = New-Object byte[] ($stride * $size)
        [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $pixels, 0, $pixels.Length)
    }
    finally {
        $Bitmap.UnlockBits($data)
    }
    $stream = New-Object System.IO.MemoryStream
    $writer = New-Object System.IO.BinaryWriter($stream)
    foreach ($value in 40, $size, ($size * 2)) { $writer.Write([int]$value) }
    $writer.Write([int16]1)
    $writer.Write([int16]32)
    foreach ($value in 0, ($size * $size * 4), 0, 0, 0, 0) { $writer.Write([int]$value) }
    for ($row = $size - 1; $row -ge 0; $row--) { $writer.Write($pixels, $row * $stride, $size * 4) }
    $writer.Write((New-Object byte[] ([int]([Math]::Ceiling($size / 32.0) * 4) * $size)))
    $writer.Flush()
    return , $stream.ToArray()
}

# The MOSE icon as an .ico file, at each size Windows shows (title bar, taskbar, desktop, large icons).
function New-MoseIconFile([string]$Path) {
    $sizes = @(16, 20, 24, 32, 40, 48, 64, 256)
    $frames = @(foreach ($size in $sizes) {
            $image = New-MoseIconImage $size
            try { , (ConvertTo-IconFrame $image) } finally { $image.Dispose() }
        })
    $stream = New-Object System.IO.MemoryStream
    $writer = New-Object System.IO.BinaryWriter($stream)
    $writer.Write([int16]0)
    $writer.Write([int16]1)
    $writer.Write([int16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $side = if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] }
        $writer.Write([byte]$side)
        $writer.Write([byte]$side)
        $writer.Write([byte]0)
        $writer.Write([byte]0)
        $writer.Write([int16]1)
        $writer.Write([int16]32)
        $writer.Write([int]$frames[$i].Length)
        $writer.Write([int]$offset)
        $offset += $frames[$i].Length
    }
    foreach ($frame in $frames) { $writer.Write([byte[]]$frame) }
    $writer.Flush()
    [System.IO.File]::WriteAllBytes($Path, $stream.ToArray())
}

# MOSE.ico next to the scripts, for the window and the desktop shortcut: made again when this script is newer.
# Where the folder can't be written, in the temporary folder. $null when it can't be made.
function Get-MoseIconPath {
    $path = Join-Path $PSScriptRoot "MOSE.ico"
    if ((Test-Path -LiteralPath $path -PathType Leaf) -and (Get-Item -LiteralPath $path).LastWriteTime -ge (Get-Item -LiteralPath $PSCommandPath).LastWriteTime) {
        return $path
    }
    foreach ($candidate in @($path, (Join-Path ([System.IO.Path]::GetTempPath()) "MOSE-icon.ico"))) {
        try {
            New-MoseIconFile $candidate
            return $candidate
        }
        catch { }
    }
    return $null
}

$script:ShortcutName = "MOSE Script Manager.lnk"

# The desktop folder of a Windows user signed in, read in their registry (loaded while they are signed in).
function Get-UserDesktop([string]$Sid) {
    $profilePath = "$((Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$Sid" -ErrorAction SilentlyContinue).ProfileImagePath)"
    $raw = ""
    $key = [Microsoft.Win32.Registry]::Users.OpenSubKey("$Sid\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders")
    if ($key) {
        try { $raw = "$($key.GetValue('Desktop', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))" } finally { $key.Close() }
    }
    if (-not $raw -and $profilePath) { $raw = Join-Path $profilePath "Desktop" }
    if ($profilePath) { $raw = $raw -replace '%USERPROFILE%', $profilePath.Replace('$', '$$') }
    $folder = [Environment]::ExpandEnvironmentVariables($raw)
    if ($folder -and (Test-Path -LiteralPath $folder -PathType Container)) { return $folder }
    return ""
}

# The desktops a shortcut can go on: that of the Windows user signed in at this screen, who may not be the account
# running the Script Manager (Run as another user, an administrator's account); that of this account; every user's.
function Get-ShortcutDesktops {
    $desktops = New-Object System.Collections.Generic.List[object]
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    try {
        $session = (Get-Process -Id $PID).SessionId
        $explorer = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" -ErrorAction Stop) | Select-Object -First 1
        if ($explorer) {
            $sid = "$((Invoke-CimMethod -InputObject $explorer -MethodName GetOwnerSid -ErrorAction Stop).Sid)"
            if ($sid -and $sid -ne $me) {
                $folder = Get-UserDesktop $sid
                $name = "$((Invoke-CimMethod -InputObject $explorer -MethodName GetOwner -ErrorAction Stop).User)"
                if ($folder) { $desktops.Add([pscustomobject]@{ Label = "The desktop of $name, signed in"; Folder = $folder }) }
            }
        }
    }
    catch { }
    $desktops.Add([pscustomobject]@{ Label = "The desktop of $env:USERNAME$(if ($desktops.Count) { ', running the Script Manager' })"; Folder = [Environment]::GetFolderPath("Desktop") })
    $desktops.Add([pscustomobject]@{ Label = "Every user's desktop (Public; as administrator)"; Folder = [Environment]::GetFolderPath("CommonDesktopDirectory") })
    return $desktops
}

# The shortcut on a desktop: where it opens MOSE from, and whether it runs as administrator. $null when there is none.
function Get-MoseShortcut([string]$Folder) {
    $path = Join-Path $Folder $script:ShortcutName
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return $null
    }
    $arguments = ""
    $shell = New-Object -ComObject WScript.Shell
    try { $arguments = "$($shell.CreateShortcut($path).Arguments)" } catch { } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
    $bytes = [System.IO.File]::ReadAllBytes($path)
    return [pscustomobject]@{
        Path    = $path
        ToHere  = $arguments.IndexOf((Join-Path $PSScriptRoot "Start.ps1"), [StringComparison]::OrdinalIgnoreCase) -ge 0
        AsAdmin = $bytes.Length -gt 0x15 -and [bool]($bytes[0x15] -band 0x20)
    }
}

# Puts the shortcut on a desktop: Windows PowerShell running Start.ps1 -Gui from this folder (the scripts updated,
# then this window), with the MOSE icon, run as administrator when asked. Returns its path.
function New-MoseShortcut([string]$Folder, [bool]$AsAdmin) {
    $path = Join-Path $Folder $script:ShortcutName
    $icon = Get-MoseIconPath
    $shell = New-Object -ComObject WScript.Shell
    try {
        $link = $shell.CreateShortcut($path)
        $link.TargetPath = Join-Path $env:windir "System32\WindowsPowerShell\v1.0\powershell.exe"
        $link.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $PSScriptRoot 'Start.ps1')`" -Gui"
        $link.WorkingDirectory = $PSScriptRoot
        if ($icon) { $link.IconLocation = "$icon,0" }
        $link.Description = "MOSE Script Manager: the reports and the tools (Start.ps1 -Gui)"
        $link.Save()
    }
    finally {
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
    }
    # Run as administrator: a flag of the shortcut's header (byte 0x15, bit 0x20), which WScript can't set.
    $bytes = [System.IO.File]::ReadAllBytes($path)
    if ($AsAdmin) { $bytes[0x15] = $bytes[0x15] -bor 0x20 } else { $bytes[0x15] = $bytes[0x15] -band 0xDF }
    [System.IO.File]::WriteAllBytes($path, $bytes)
    return $path
}

# Settings: the desktop shortcut, put on the desktop chosen or removed from it.
function Show-Settings {
    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = "Settings"
    $dialog.Font = $form.Font
    if ($form.Icon) { $dialog.Icon = $form.Icon }
    $dialog.FormBorderStyle = "FixedDialog"
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.StartPosition = "CenterParent"
    $dialog.AutoSize = $true
    $dialog.AutoSizeMode = "GrowAndShrink"

    $panel = New-Object System.Windows.Forms.FlowLayoutPanel
    $panel.FlowDirection = "TopDown"
    $panel.WrapContents = $false
    $panel.AutoSize = $true
    $panel.Padding = New-Object System.Windows.Forms.Padding(12)
    $dialog.Controls.Add($panel)

    $title = New-Object System.Windows.Forms.Label
    $title.Text = "Desktop shortcut"
    $title.AutoSize = $true
    $title.Font = New-Object System.Drawing.Font($form.Font, [System.Drawing.FontStyle]::Bold)
    $panel.Controls.Add($title)
    $about = New-Object System.Windows.Forms.Label
    $about.Text = "A shortcut ""MOSE Script Manager"" with the MOSE icon, that opens this window from $PSScriptRoot (Start.ps1 -Gui: the scripts are updated first)."
    $about.AutoSize = $true
    $about.MaximumSize = New-Object System.Drawing.Size(480, 0)
    $about.Margin = New-Object System.Windows.Forms.Padding(3, 3, 3, 8)
    $panel.Controls.Add($about)

    $choices = @()
    foreach ($desktop in Get-ShortcutDesktops) {
        $choice = New-Object System.Windows.Forms.RadioButton
        $choice.Text = $desktop.Label
        $choice.Tag = $desktop.Folder
        $choice.AutoSize = $true
        $choice.Checked = $choices.Count -eq 0
        $panel.Controls.Add($choice)
        $choices += $choice
    }
    $adminBox = New-Object System.Windows.Forms.CheckBox
    $adminBox.Text = "Run as administrator (the tools need it)"
    $adminBox.AutoSize = $true
    $adminBox.Checked = $true
    $adminBox.Margin = New-Object System.Windows.Forms.Padding(3, 8, 3, 3)
    $panel.Controls.Add($adminBox)

    $status = New-Object System.Windows.Forms.Label
    $status.AutoSize = $true
    $status.MaximumSize = New-Object System.Drawing.Size(480, 0)
    $status.Margin = New-Object System.Windows.Forms.Padding(3, 8, 3, 8)
    $panel.Controls.Add($status)

    $row = New-Object System.Windows.Forms.FlowLayoutPanel
    $row.AutoSize = $true
    $row.WrapContents = $false
    $panel.Controls.Add($row)
    $create = New-Object System.Windows.Forms.Button
    $create.Text = "Create / update"
    $create.AutoSize = $true
    $row.Controls.Add($create)
    $remove = New-Object System.Windows.Forms.Button
    $remove.Text = "Remove"
    $remove.AutoSize = $true
    $row.Controls.Add($remove)
    $close = New-Object System.Windows.Forms.Button
    $close.Text = "Close"
    $close.AutoSize = $true
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $row.Controls.Add($close)
    $dialog.CancelButton = $close

    # -AutoClean deletes this folder when MOSE ends: a shortcut to it would open nothing.
    $autoClean = $env:MOSE_AUTOCLEAN -eq "1"
    $showState = {
        param([string]$Said)
        $folder = "$((@($choices | Where-Object { $_.Checked }) | Select-Object -First 1).Tag)"
        $shortcut = Get-MoseShortcut $folder
        $state = if ($autoClean) { "This folder is deleted when MOSE ends (-AutoClean): a shortcut to it would open nothing. Run Start.ps1 without -AutoClean to make one." }
        elseif (-not $shortcut) { "Not on that desktop yet." }
        elseif (-not $shortcut.ToHere) { "On that desktop, opening MOSE from another folder: Create / update points it here." }
        else { "On that desktop$(if ($shortcut.AsAdmin) { ', run as administrator' } else { '' })." }
        $status.Text = (@($Said, $state) | Where-Object { $_ }) -join " "
        $status.ForeColor = if ($Said -match "^Could not") { [System.Drawing.Color]::Firebrick } else { [System.Drawing.SystemColors]::ControlText }
        $create.Enabled = -not $autoClean
        $remove.Enabled = [bool]$shortcut
        if ($shortcut) { $adminBox.Checked = $shortcut.AsAdmin }
    }
    foreach ($choice in $choices) { $choice.Add_CheckedChanged({ if ($this.Checked) { & $showState "" } }) }
    $create.Add_Click({
        $folder = "$((@($choices | Where-Object { $_.Checked }) | Select-Object -First 1).Tag)"
        try {
            $made = New-MoseShortcut -Folder $folder -AsAdmin $adminBox.Checked
            & $showState "Made: $made."
        }
        catch {
            & $showState "Could not make it: $($_.Exception.Message)$(if ($folder -eq [Environment]::GetFolderPath('CommonDesktopDirectory')) { ' (every user''s desktop needs the Script Manager run as administrator)' })"
        }
    })
    $remove.Add_Click({
        $folder = "$((@($choices | Where-Object { $_.Checked }) | Select-Object -First 1).Tag)"
        try {
            Remove-Item -LiteralPath (Join-Path $folder $script:ShortcutName) -Force -ErrorAction Stop
            & $showState "Removed."
        }
        catch {
            & $showState "Could not remove it: $($_.Exception.Message)"
        }
    })
    & $showState ""
    [void]$dialog.ShowDialog($form)
    $dialog.Dispose()
}

# Form
$form = New-Object System.Windows.Forms.Form
$form.Text = "MOSE Script Manager"
$form.Size = New-Object System.Drawing.Size(780, 680)
$form.StartPosition = "CenterScreen"
$form.Font = New-Object System.Drawing.Font("Segoe UI", 9)
try {
    $iconPath = Get-MoseIconPath
    if ($iconPath) { $form.Icon = New-Object System.Drawing.Icon($iconPath) }
}
catch { }

# Controls are docked in reverse order of adding: the output fills what the list and buttons leave.
$output = New-Object System.Windows.Forms.TextBox
$output.Multiline = $true
$output.ReadOnly = $true
$output.ScrollBars = "Vertical"
$output.Dock = "Fill"
$output.Font = New-Object System.Drawing.Font("Consolas", 9)
$output.BackColor = [System.Drawing.SystemColors]::Window
$form.Controls.Add($output)

$buttons = New-Object System.Windows.Forms.FlowLayoutPanel
$buttons.Dock = "Top"
$buttons.AutoSize = $true
$buttons.Padding = New-Object System.Windows.Forms.Padding(4)
$form.Controls.Add($buttons)

$list = New-Object System.Windows.Forms.ListView
$list.View = "Details"
$list.CheckBoxes = $true
$list.FullRowSelect = $true
$list.HideSelection = $false
$list.Dock = "Top"
$list.Height = 340
$list.Groups.Add("Scripts", "Reports: run with Start.ps1 when checked") | Out-Null
$list.Groups.Add("Tools", "Tools: run only when started here, after their options window") | Out-Null
$list.Columns.Add("Script (checked = runs with Start.ps1)", 320) | Out-Null
$list.Columns.Add("Status", 200) | Out-Null
$list.Columns.Add("Last run", 180) | Out-Null
$form.Controls.Add($list)

function Add-Button {
    param(
        [string]$Text,
        [scriptblock]$OnClick
    )

    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.AutoSize = $true
    $button.Add_Click($OnClick)
    $buttons.Controls.Add($button)
}

# What a tool says it does and its options, read from its help and its param() block without running it. Each option:
# Name, Kind (Switch, Bool, Choice, Number, List, Text, or Other for what can't be typed, such as a credential),
# Type, Choices, Default (as written in the script) and Help.
function Get-ToolOptions {
    param(
        [string]$Path
    )

    # CanPropose: the tool has a hidden -ProposedOptions that says what this computer is set to (see Show-ToolOptions).
    $result = [pscustomobject]@{ Synopsis = ""; Options = @(); CanPropose = $false }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $result
    }

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    $help = $null
    try { $help = $ast.GetHelpContent() } catch { }
    if ($help -and $help.Synopsis) {
        $result.Synopsis = ($help.Synopsis -replace '\s+', ' ').Trim()
    }
    if (-not $ast.ParamBlock) {
        return $result
    }

    $numbers = @([int], [long], [double], [decimal], [byte], [int16], [uint16], [uint32], [uint64], [single])
    $result.Options = @(foreach ($parameter in $ast.ParamBlock.Parameters) {
        $name = $parameter.Name.VariablePath.UserPath
        $type = $parameter.StaticType
        $choices = @()
        $helpMessage = ""
        $hidden = $false
        foreach ($attribute in $parameter.Attributes) {
            if ($attribute -isnot [System.Management.Automation.Language.AttributeAst]) {
                continue
            }
            if ($attribute.TypeName.Name -eq "ValidateSet") {
                $choices = @($attribute.PositionalArguments | ForEach-Object { "$($_.SafeGetValue())" })
            }
            # [Parameter(HelpMessage = '...')], the help of a script without comment help (Audit.ps1), and
            # [Parameter(DontShow)], an option set by another script, not by hand.
            if ($attribute.TypeName.Name -eq "Parameter") {
                foreach ($argument in $attribute.NamedArguments) {
                    if ($argument.ArgumentName -eq "HelpMessage") {
                        try { $helpMessage = "$($argument.Argument.SafeGetValue())" } catch { }
                    }
                    if ($argument.ArgumentName -eq "DontShow") {
                        $hidden = $argument.ExpressionOmitted
                        if (-not $hidden) {
                            try { $hidden = [bool]$argument.Argument.SafeGetValue() } catch { }
                        }
                    }
                }
            }
        }
        if ($hidden) {
            if ($name -eq "ProposedOptions" -and $type -eq [switch]) {
                $result.CanPropose = $true
            }
            continue
        }

        # Several values, even from a fixed list (Audit.ps1 -Skip Network,SpeedTest), are typed with commas.
        $kind = "Other"
        if ($type -eq [switch]) { $kind = "Switch" }
        elseif ($type -eq [bool]) { $kind = "Bool" }
        elseif ($type.IsArray -and ($type.GetElementType() -eq [string] -or $numbers -contains $type.GetElementType())) { $kind = "List" }
        elseif ($choices.Count -gt 0) { $kind = "Choice" }
        elseif ($numbers -contains $type) { $kind = "Number" }
        elseif ($type -eq [string] -or $type -eq [object]) { $kind = "Text" }

        $text = ($helpMessage -replace '\s+', ' ').Trim()
        if ($help -and $help.Parameters.ContainsKey($name.ToUpperInvariant())) {
            $text = ($help.Parameters[$name.ToUpperInvariant()] -replace '\s+', ' ').Trim()
        }
        if ($kind -eq "List" -and $choices.Count -gt 0) {
            $text = ("$text One or more of: $($choices -join ', ').").Trim()
        }

        [pscustomobject]@{
            Name    = $name
            Kind    = $kind
            Type    = $type
            Choices = $choices
            Default = $(if ($parameter.DefaultValue) { $parameter.DefaultValue.Extent.Text } else { "" })
            Help    = $text
        }
    })

    return $result
}

# The options given with a tool's entry in the list (e.g. "Update-Veeam.ps1 -Diagnose"): Values by option name, and
# Other, the text of those that are not among its options.
function ConvertFrom-ToolArguments {
    param(
        [string]$Arguments,
        [object[]]$Options
    )

    $values = @{}
    $other = @()
    if ($Arguments.Trim()) {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput("x $Arguments", [ref]$tokens, [ref]$errors)
        $command = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)
        if (-not $command) {
            return [pscustomobject]@{ Values = $values; Other = $Arguments.Trim() }
        }

        $elements = @($command.CommandElements | Select-Object -Skip 1)
        for ($i = 0; $i -lt $elements.Count; $i++) {
            $element = $elements[$i]
            $option = $null
            if ($element -is [System.Management.Automation.Language.CommandParameterAst]) {
                $option = $Options | Where-Object { $_.Name -eq $element.ParameterName -and $_.Kind -ne "Other" } | Select-Object -First 1
            }
            if (-not $option) {
                $other += $element.Extent.Text
                continue
            }

            $valueAst = $null
            if ($element.Argument) {
                $valueAst = $element.Argument
            }
            elseif ($option.Kind -ne "Switch" -and $i + 1 -lt $elements.Count -and $elements[$i + 1] -isnot [System.Management.Automation.Language.CommandParameterAst]) {
                $i++
                $valueAst = $elements[$i]
            }

            if ($valueAst) {
                $value = $valueAst.Extent.Text
                try { $value = $valueAst.SafeGetValue() } catch { }
                if ($option.Kind -in "Switch", "Bool") {
                    $values[$option.Name] = [bool]$value
                }
                else {
                    $values[$option.Name] = (@($value) | ForEach-Object { "$_" }) -join ", "
                }
            }
            elseif ($option.Kind -eq "Switch") {
                $values[$option.Name] = $true
            }
            else {
                $other += $element.Extent.Text
            }
        }
    }

    return [pscustomobject]@{ Values = $values; Other = ($other -join " ") }
}

# The command-line options for the values chosen: a switch when ticked, a yes/no as -Name:$true or -Name:$false,
# a text in quotes as it was typed, a list from its commas; then the other options, as they were typed.
function Join-ToolArguments {
    param(
        [object[]]$Options,
        [hashtable]$Values,
        [string]$Other
    )

    $parts = @()
    foreach ($option in $Options) {
        if (-not $Values.ContainsKey($option.Name) -or $null -eq $Values[$option.Name]) {
            continue
        }

        $value = $Values[$option.Name]
        if ($option.Kind -eq "Switch") {
            if ($value) { $parts += "-$($option.Name)" }
        }
        elseif ($option.Kind -eq "Bool") {
            $parts += "-$($option.Name):`$$(([bool]$value).ToString().ToLowerInvariant())"
        }
        elseif ($option.Kind -eq "Number") {
            if ("$value".Trim()) { $parts += "-$($option.Name) $("$value".Trim())" }
        }
        elseif ($option.Kind -eq "List") {
            $items = @("$value" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            if ($items.Count -gt 0) {
                $parts += "-$($option.Name) " + (($items | ForEach-Object { "'" + ($_ -replace "'", "''") + "'" }) -join ",")
            }
        }
        elseif ("$value".Trim()) {
            $parts += "-$($option.Name) '" + ("$value".Trim() -replace "'", "''") + "'"
        }
    }
    if ($Other -and $Other.Trim()) {
        $parts += $Other.Trim()
    }

    return ($parts -join " ")
}

# The values set in the options window, by option name.
function Get-ToolDialogValues {
    $values = @{}
    foreach ($option in $script:ToolDialog.Options) {
        if (-not $script:ToolDialog.Inputs.ContainsKey($option.Name)) {
            continue
        }
        $control = $script:ToolDialog.Inputs[$option.Name]
        if ($option.Kind -eq "Switch") {
            $values[$option.Name] = $control.Checked
        }
        elseif ($option.Kind -eq "Bool") {
            $values[$option.Name] = @($null, $true, $false)[[Math]::Max(0, $control.SelectedIndex)]
        }
        else {
            $values[$option.Name] = $control.Text
        }
    }
    return $values
}

function Update-ToolPreview {
    if (-not $script:ToolDialog) {
        return
    }
    $arguments = Join-ToolArguments -Options $script:ToolDialog.Options -Values (Get-ToolDialogValues) -Other $script:ToolDialog.Other.Text
    $script:ToolDialog.Preview.Text = "$($script:ToolDialog.File) $arguments".Trim()
}

# The options window of a tool: what it does, each of its options with its help (preset from its entry in the list,
# and -Silent when Silent tools is ticked), and the command it runs. Returns the options chosen, or $null.
function Show-ToolOptions {
    param(
        [string]$File,
        [string]$Path,
        [string]$Arguments
    )

    $info = Get-ToolOptions $Path
    $options = @($info.Options)
    $preset = ConvertFrom-ToolArguments -Arguments $Arguments -Options $options
    $hasSilent = @($options | Where-Object { $_.Name -eq "Silent" -and $_.Kind -eq "Switch" }).Count -gt 0
    if ($silentBox.Checked -and $hasSilent) {
        $preset.Values["Silent"] = $true
    }

    # A tool can propose what this computer is set to (Force-WSUS-Client.ps1: its WSUS server), read by the tool
    # with -ProposedOptions without changing anything: it fills the fields the list entry left empty, and says so.
    $proposedNote = ""
    if ($info.CanPropose) {
        try {
            $proposal = & $Path -ProposedOptions | Select-Object -Last 1
            if ($proposal -and $proposal.PSObject.Properties["Options"]) {
                $proposedNote = "$($proposal.Note)"
                foreach ($key in @($proposal.Options.Keys)) {
                    if (-not $preset.Values.ContainsKey($key) -and @($options | Where-Object { $_.Name -eq $key }).Count -gt 0) {
                        $preset.Values[$key] = $proposal.Options[$key]
                    }
                }
            }
        }
        catch {
            $proposedNote = ""
        }
    }

    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = "Run $File"
    $dialog.Font = $form.Font
    if ($form.Icon) { $dialog.Icon = $form.Icon }
    $dialog.StartPosition = "CenterParent"
    $dialog.MinimizeBox = $false
    $dialog.MaximizeBox = $false
    $dialog.ShowInTaskbar = $false
    $dialog.ClientSize = New-Object System.Drawing.Size(700, 300)
    $dialog.MinimumSize = New-Object System.Drawing.Size(560, 260)

    $layout = New-Object System.Windows.Forms.TableLayoutPanel
    $layout.Dock = "Fill"
    $layout.Padding = New-Object System.Windows.Forms.Padding(10)
    $layout.ColumnCount = 1
    $layout.RowCount = 4
    $layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100))) | Out-Null
    foreach ($style in "AutoSize", "Percent", "AutoSize", "AutoSize") {
        $layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle($style, 100))) | Out-Null
    }
    $dialog.Controls.Add($layout)

    $aboutText = if ($info.Synopsis) { $info.Synopsis } else { $File }
    if ($proposedNote) {
        $aboutText += "`r`n`r`n$proposedNote"
    }
    if ($silentBox.Checked -and -not $hasSilent) {
        $aboutText += "`r`n`r`n$File has no -Silent: it runs as usual, with its questions."
    }
    # Labels show an & as it is (e.g. "Backup & Replication"), not as the underline of a shortcut key.
    $about = New-Object System.Windows.Forms.Label
    $about.UseMnemonic = $false
    $about.Text = $aboutText
    $about.AutoSize = $true
    $about.MaximumSize = New-Object System.Drawing.Size(670, 0)
    $about.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
    $layout.Controls.Add($about, 0, 0)

    $panel = New-Object System.Windows.Forms.TableLayoutPanel
    $panel.Dock = "Fill"
    $panel.AutoScroll = $true
    $panel.ColumnCount = 2
    $panel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("AutoSize"))) | Out-Null
    $panel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100))) | Out-Null
    $layout.Controls.Add($panel, 0, 1)

    $script:ToolDialog = @{ File = $File; Options = $options; Inputs = @{}; Other = $null; Preview = $null }
    $gray = [System.Drawing.SystemColors]::GrayText
    $helpWidth = 470

    # One row per option: its name (a tick box for a switch), then its field and its help.
    $rows = @($options) + @([pscustomobject]@{ Name = ""; Kind = "OtherText"; Default = ""; Help = "Other options, typed as in PowerShell, e.g. -WhatIf." })
    foreach ($option in $rows) {
        $help = New-Object System.Windows.Forms.Label
        $help.UseMnemonic = $false
        $help.AutoSize = $true
        $help.MaximumSize = New-Object System.Drawing.Size($helpWidth, 0)
        $help.ForeColor = $gray
        $help.Margin = New-Object System.Windows.Forms.Padding(3, 0, 3, 8)
        $help.Text = $option.Help
        if ($option.Kind -ne "OtherText" -and $option.Default -and $option.Help -notmatch 'default') {
            $help.Text = ("$($option.Help) Default: $($option.Default).").Trim()
        }

        $name = $null
        $field = $null
        $value = $null
        if ($preset.Values.ContainsKey("$($option.Name)")) {
            $value = $preset.Values[$option.Name]
        }

        switch ($option.Kind) {
            "Switch" {
                $name = New-Object System.Windows.Forms.CheckBox
                $name.Text = "-$($option.Name)"
                $name.AutoSize = $true
                $name.Checked = [bool]$value
                $name.Add_CheckedChanged({ Update-ToolPreview })
                $script:ToolDialog.Inputs[$option.Name] = $name
            }
            "Bool" {
                $field = New-Object System.Windows.Forms.ComboBox
                $field.DropDownStyle = "DropDownList"
                $field.Width = 200
                $default = if ($option.Default) { " (default: $($option.Default))" } else { "" }
                $field.Items.AddRange(@("Not given$default", "Yes (`$true)", "No (`$false)"))
                $field.SelectedIndex = if ($null -eq $value) { 0 } elseif ($value) { 1 } else { 2 }
                $field.Add_SelectedIndexChanged({ Update-ToolPreview })
                $script:ToolDialog.Inputs[$option.Name] = $field
            }
            "Choice" {
                $field = New-Object System.Windows.Forms.ComboBox
                $field.DropDownStyle = "DropDownList"
                $field.Width = 200
                $field.Items.Add("") | Out-Null
                $field.Items.AddRange([object[]]$option.Choices)
                $field.SelectedIndex = [Math]::Max(0, $field.Items.IndexOf("$value"))
                $field.Add_SelectedIndexChanged({ Update-ToolPreview })
                $script:ToolDialog.Inputs[$option.Name] = $field
            }
            "OtherText" {
                $name = New-Object System.Windows.Forms.Label
                $name.Text = "Other"
                $field = New-Object System.Windows.Forms.TextBox
                $field.Width = $helpWidth
                $field.Text = $preset.Other
                $field.Add_TextChanged({ Update-ToolPreview })
                $script:ToolDialog.Other = $field
            }
            "Other" {
                $help.Text = ("$($option.Help) Can't be set here.").Trim()
            }
            default {
                $field = New-Object System.Windows.Forms.TextBox
                $field.Width = if ($option.Kind -eq "Number") { 100 } else { $helpWidth }
                if ($null -ne $value) { $field.Text = "$value" }
                $field.Add_TextChanged({ Update-ToolPreview })
                $script:ToolDialog.Inputs[$option.Name] = $field
                if ($option.Kind -eq "List") {
                    $help.Text = ("$($help.Text) Several: separated by commas.").Trim()
                }
            }
        }

        if (-not $name) {
            $name = New-Object System.Windows.Forms.Label
            $name.Text = "-$($option.Name)"
        }
        if ($name -is [System.Windows.Forms.Label]) {
            $name.AutoSize = $true
            $name.Margin = New-Object System.Windows.Forms.Padding(3, 6, 3, 3)
            if ($option.Kind -eq "Other") { $name.ForeColor = $gray }
        }

        $right = New-Object System.Windows.Forms.FlowLayoutPanel
        $right.FlowDirection = "TopDown"
        $right.WrapContents = $false
        $right.AutoSize = $true
        $right.Margin = New-Object System.Windows.Forms.Padding(0)
        if ($field) { $right.Controls.Add($field) }
        if ($help.Text) {
            if (-not $field) { $help.Margin = New-Object System.Windows.Forms.Padding(3, 4, 3, 8) }
            $right.Controls.Add($help)
        }

        $row = $panel.RowCount
        $panel.RowCount = $row + 1
        $panel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize"))) | Out-Null
        $panel.Controls.Add($name, 0, $row)
        $panel.Controls.Add($right, 1, $row)
    }

    $preview = New-Object System.Windows.Forms.TextBox
    $preview.ReadOnly = $true
    $preview.Dock = "Fill"
    $preview.Font = New-Object System.Drawing.Font("Consolas", 9)
    $preview.Margin = New-Object System.Windows.Forms.Padding(0, 8, 0, 4)
    $script:ToolDialog.Preview = $preview
    $layout.Controls.Add($preview, 0, 2)

    $bar = New-Object System.Windows.Forms.FlowLayoutPanel
    $bar.FlowDirection = "RightToLeft"
    $bar.AutoSize = $true
    $bar.Dock = "Fill"
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = "Cancel"
    $cancel.AutoSize = $true
    $cancel.DialogResult = "Cancel"
    $run = New-Object System.Windows.Forms.Button
    $run.Text = "&Run on this computer"
    $run.AutoSize = $true
    $run.Add_Click({
        # A number typed wrong would stop the tool at once: said here instead.
        foreach ($option in $script:ToolDialog.Options) {
            if ($option.Kind -eq "Number" -and $script:ToolDialog.Inputs.ContainsKey($option.Name)) {
                $typed = $script:ToolDialog.Inputs[$option.Name].Text.Trim()
                if ($typed -and $null -eq ($typed -as $option.Type)) {
                    [System.Windows.Forms.MessageBox]::Show("-$($option.Name) needs a number.", "Script Manager") | Out-Null
                    return
                }
            }
        }
        $this.FindForm().DialogResult = "OK"
    })
    $bar.Controls.Add($cancel)
    $bar.Controls.Add($run)
    $layout.Controls.Add($bar, 0, 3)
    # Esc cancels; Enter does not run it, as a tool changes this computer.
    $dialog.CancelButton = $cancel

    Update-ToolPreview

    # As high as its options need, up to most of the screen; scrolled beyond.
    $wanted = $about.PreferredSize.Height + $panel.PreferredSize.Height + 130
    $screen = [System.Windows.Forms.Screen]::FromControl($form).WorkingArea.Height
    $dialog.ClientSize = New-Object System.Drawing.Size(700, [int][Math]::Min([Math]::Max($wanted, 260), $screen * 0.85))

    $answer = $dialog.ShowDialog($form)
    $chosen = $null
    if ($answer -eq "OK") {
        $chosen = Join-ToolArguments -Options $options -Values (Get-ToolDialogValues) -Other $script:ToolDialog.Other.Text
    }
    $script:ToolDialog = $null
    $dialog.Dispose()
    return $chosen
}

function Start-ScriptItem {
    param(
        [object]$Item,
        # Started again after the download of its scripts.
        [switch]$AfterDownload
    )

    # A tool can be listed with its options, e.g. "Clean-WinSxS.ps1 -AnalyzeOnly".
    $file = $Item.Text
    $arguments = ""
    if ($file -match '^(.+?\.ps1)\s+(.+)$') {
        $file = $Matches[1]
        $arguments = $Matches[2]
    }
    $path = Join-Path $PSScriptRoot $file

    # A tool not here yet, or without a file it needs: the tools are only downloaded where they are used (ToolFiles
    # in the config, with the files each one needs), and so are the audit's and Keeper's scripts. Start.ps1 downloads
    # it first, then its options window opens; once only, so that a download that fails is said, not tried forever.
    if ($Item.Tag -eq "Tool") {
        $config = Get-Content -Path $ConfigPath -Raw | ConvertFrom-Json
        $download = ""
        $toolFiles = $config.PSObject.Properties["ToolFiles"]
        if ($toolFiles -and $toolFiles.Value.PSObject.Properties[$file]) {
            $needs = @($file) + @($toolFiles.Value.$file | Where-Object { $_ })
            if (@($needs | Where-Object { -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $_) -PathType Leaf) }).Count -gt 0) {
                $download = "-Tool '$($file -replace "'", "''")' -UpdateOnly"
            }
        }
        elseif (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            $group = @('Audit', 'Keeper' | Where-Object { $config.PSObject.Properties[$_] -and @($config.$_) -contains $file }) | Select-Object -First 1
            if ($group) {
                $download = "-$group -UpdateOnly"
            }
        }
        if ($download -and $AfterDownload) {
            $script:Log += "$file could not be downloaded: see the lines above.`r`n`r`n"
            Set-ItemStatus -Item $Item -Status "Not downloaded"
            Show-Output $script:Log
            return
        }
        if ($download) {
            $script:Log += "$file is not on this computer yet: Start.ps1 $download downloads it first.`r`n"
            Show-Output $script:Log
            Add-Job -Label "Download of $file" -Path (Join-Path $PSScriptRoot "Start.ps1") -Arguments $download -Item $Item -Hidden -ThenStart $Item
            return
        }
    }

    # A tool changes this computer, and a double-click is enough to start it: its options window comes first, and
    # it runs only with its Run button.
    if ($Item.Tag -eq "Tool" -and (Test-Path -LiteralPath $path -PathType Leaf)) {
        $chosen = Show-ToolOptions -File $file -Path $path -Arguments $arguments
        if ($null -eq $chosen) {
            return
        }
        Add-Job -Label "$file $chosen".Trim() -Path $path -Arguments $chosen -Item $Item
        return
    }

    # A report started while Debug log is ticked writes its debug log too, when it takes -DebugLog (Report.ps1).
    $label = $Item.Text
    if ($debugBox.Checked -and $arguments -notmatch '(^|\s)-DebugLog\b' -and @((Get-ToolOptions $path).Options | Where-Object { $_.Name -eq "DebugLog" }).Count -gt 0) {
        $arguments = "$arguments -DebugLog".Trim()
        $label = "$label -DebugLog"
    }
    Add-Job -Label $label -Path $path -Arguments $arguments -Item $Item
}

Add-Button "Run selected" {
    $selected = @($list.SelectedItems)
    if ($selected.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("Select a script in the list first.", "Script Manager") | Out-Null
        return
    }
    $selected | ForEach-Object { Start-ScriptItem $_ }
}

Add-Button "Run all turned on" {
    @($list.CheckedItems) | ForEach-Object { Start-ScriptItem $_ }
}

# Ticked: the options window of a tool started here has -Silent ticked, when the tool has it. Unticked each time the
# window opens.
$silentBox = New-Object System.Windows.Forms.CheckBox
$silentBox.Text = "Silent tools (-Silent)"
$silentBox.AutoSize = $true
$silentBox.Margin = New-Object System.Windows.Forms.Padding(8, 7, 8, 3)
$buttons.Controls.Add($silentBox)
$tips = New-Object System.Windows.Forms.ToolTip
$tips.SetToolTip($silentBox, "Tools started while this is ticked have -Silent ticked in their options window: they ask nothing, they check and fix what they can.")

# Ticked: a report started here (Run selected, Run all turned on, a double-click) also writes its debug log, where
# each failed server stopped with the call stack (Report.ps1 -DebugLog). Ticked by Start.ps1 -Gui -DebugLog.
$debugBox = New-Object System.Windows.Forms.CheckBox
$debugBox.Text = "Debug log (reports)"
$debugBox.AutoSize = $true
$debugBox.Checked = [bool]$DebugLog
$debugBox.Margin = New-Object System.Windows.Forms.Padding(8, 7, 8, 3)
$buttons.Controls.Add($debugBox)
$tips.SetToolTip($debugBox, "Reports started while this is ticked also write a debug log next to the scripts: where each failed server stopped, with the call stack (-DebugLog).")

# Opens in its own window, like the reports, to ask for the servers and credentials.
Add-Button "Configure client" {
    Add-Job -Label "Configure client" -Path (Join-Path $PSScriptRoot "Configure.ps1")
}

# The report with sample data, to check its sections quickly: no server is contacted.
Add-Button "Sample report (dry run)" {
    Add-Job -Label "Sample report (dry run)" -Path (Join-Path $PSScriptRoot "Report.ps1") -Arguments "-DryRun"
}

# The report, with a debug log of where each failed server stopped and the call stack.
# A partial report: the servers are picked in the report's window.
Add-Button "Report of some servers" {
    Add-Job -Label "Report of some servers" -Path (Join-Path $PSScriptRoot "Report.ps1") -Arguments "-Choose"
}

Add-Button "Report with debug log" {
    Add-Job -Label "Report with debug log" -Path (Join-Path $PSScriptRoot "Report.ps1") -Arguments "-DebugLog"
}

# Keeper entries imported or exported over its API, independent of the report: Start.ps1 downloads
# the Keeper scripts the first time, then opens the Keeper window.
Add-Button "Keeper import/export" {
    Add-Job -Label "Keeper import/export" -Path (Join-Path $PSScriptRoot "Start.ps1") -Arguments "-Keeper -Gui"
}

# The IT audit of a client, independent of the report: Start.ps1 downloads the audit scripts the
# first time, then opens the audit window, where the client and the logins are entered.
Add-Button "IT audit" {
    Add-Job -Label "IT audit" -Path (Join-Path $PSScriptRoot "Start.ps1") -Arguments "-Audit -Gui"
}

Add-Button "Check for updates" {
    Add-Job -Label "Check for updates" -Path (Join-Path $PSScriptRoot "Start.ps1") -Arguments "-UpdateOnly" -ReloadList -Hidden
}

# The desktop shortcut, with the MOSE icon.
Add-Button "Settings" {
    Show-Settings
}

Add-Button "Clear output" {
    $script:Log = ""
    Show-Output ""
}

# A tool can't be checked, also not by the double-click that runs it.
$list.Add_ItemCheck({
    param($eventSource, $check)
    if (-not $script:Loading -and $list.Items[$check.Index].Tag -eq "Tool") {
        $check.NewValue = [System.Windows.Forms.CheckState]::Unchecked
    }
})

$list.Add_ItemChecked({
    if (-not $script:Loading) {
        Save-ScriptState
    }
})

$list.Add_ItemActivate({
    @($list.SelectedItems) | ForEach-Object { Start-ScriptItem $_ }
})

# Polls the running script for new output and starts the next queued one when it ends.
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 500
$timer.Add_Tick({
    $job = $script:Current
    if (-not $job) {
        return
    }

    $text = Read-JobOutput $job

    if (-not $job.Process.HasExited) {
        Show-Output ($script:Log + $text)
        return
    }

    $exitCode = $job.Process.ExitCode
    $lastRun = $job.Started.ToString("yyyy-MM-dd HH:mm:ss")
    if ($exitCode -eq 0) {
        $script:Log += $text + "--- Finished`r`n`r`n"
        Set-ItemStatus -Item $job.Item -Status "Finished" -LastRun $lastRun
    }
    else {
        $script:Log += $text + "--- Failed (exit code $exitCode)`r`n`r`n"
        Set-ItemStatus -Item $job.Item -Status "Failed (exit code $exitCode)" -LastRun $lastRun
    }

    Remove-Item -LiteralPath $job.OutFile, $job.RunnerFile -Force -ErrorAction SilentlyContinue
    $script:Current = $null

    if ($job.ReloadList) {
        Import-ScriptList
    }

    Show-Output $script:Log
    # A tool whose scripts this job downloaded: its options window now.
    if ($job.ThenStart -and $exitCode -eq 0) {
        Start-ScriptItem $job.ThenStart -AfterDownload
    }
    Start-NextJob
})

Import-ScriptList
$timer.Start()
[void]$form.ShowDialog()
$timer.Stop()
$form.Dispose()
