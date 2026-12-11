[CmdletBinding()]
param()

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

    # Tools only run when started from this window, never with Start.ps1: they stay unchecked.
    if ($config.PSObject.Properties["Tools"]) {
        foreach ($name in $config.Tools) {
            $item = New-Object System.Windows.Forms.ListViewItem($name)
            $item.SubItems.Add("") | Out-Null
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
        [switch]$Hidden
    )

    $script:Queue.Enqueue(@{ Label = $Label; Path = $Path; Arguments = $Arguments; Item = $Item; ReloadList = [bool]$ReloadList; Hidden = [bool]$Hidden })
    Set-ItemStatus -Item $Item -Status "Waiting..."
    Start-NextJob
}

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
    # in its window and copies it to the file shown here.
    $job.OutFile = [System.IO.Path]::GetTempFileName()
    $scriptPath = $job.Path -replace "'", "''"
    $outFile = $job.OutFile -replace "'", "''"
    $title = $job.Label -replace "'", "''"
    $command = @"
`$Host.UI.RawUI.WindowTitle = '$title'
`$code = 0
try { & '$scriptPath' $($job.Arguments) *>&1 | Tee-Object -FilePath '$outFile'; if (`$LASTEXITCODE) { `$code = `$LASTEXITCODE } }
catch { `$_ *>> '$outFile'; `$code = 1 }
exit `$code
"@

    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $PowerShellPath
    $info.Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand " + [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))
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
    $job.Process = [System.Diagnostics.Process]::Start($info)
    $script:Current = $job
    $script:Log += "=== $($job.Label)  ($($job.Started.ToString('HH:mm:ss')))`r`n"
    Set-ItemStatus -Item $job.Item -Status "Running..."
}

# Form
$form = New-Object System.Windows.Forms.Form
$form.Text = "MOSE Script Manager"
$form.Size = New-Object System.Drawing.Size(780, 680)
$form.StartPosition = "CenterScreen"
$form.Font = New-Object System.Drawing.Font("Segoe UI", 9)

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
$list.Groups.Add("Tools", "Tools: run only when started here (tick Silent tools for -Silent)") | Out-Null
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

# Whether a script has a -Silent parameter, read from its param() block without running it.
function Test-SilentParameter {
    param(
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $false
    }

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    if (-not $ast.ParamBlock) {
        return $false
    }

    return @($ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq "Silent" }).Count -gt 0
}

function Start-ScriptItem {
    param(
        [object]$Item
    )

    # A tool can be listed with its options, e.g. "Clean-WinSxS.ps1 -AnalyzeOnly".
    $file = $Item.Text
    $arguments = ""
    if ($file -match '^(.+?\.ps1)\s+(.+)$') {
        $file = $Matches[1]
        $arguments = $Matches[2]
    }
    $path = Join-Path $PSScriptRoot $file

    # A tool changes this computer, and a double-click is enough to start it.
    if ($Item.Tag -eq "Tool") {
        $note = ""
        if ($silentBox.Checked) {
            if ($arguments -match '(^|\s)-Silent\b') {
                $note = "`r`n`r`nSilent: it asks nothing, it checks and fixes what it can."
            }
            elseif (Test-SilentParameter $path) {
                $arguments = "$arguments -Silent".Trim()
                $note = "`r`n`r`nSilent: it asks nothing, it checks and fixes what it can."
            }
            else {
                $note = "`r`n`r`n$file has no -Silent: it runs as usual, with its questions."
            }
        }
        $label = "$file $arguments".Trim()
        $answer = [System.Windows.Forms.MessageBox]::Show("Run $label on this computer now?$note", "Script Manager", "YesNo", "Warning", "Button2")
        if ($answer -ne "Yes") {
            return
        }
        Add-Job -Label $label -Path $path -Arguments $arguments -Item $Item
        return
    }

    Add-Job -Label $Item.Text -Path $path -Arguments $arguments -Item $Item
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

# Ticked: a tool started here gets -Silent, when it has it. Unticked each time the window opens.
$silentBox = New-Object System.Windows.Forms.CheckBox
$silentBox.Text = "Silent tools (-Silent)"
$silentBox.AutoSize = $true
$silentBox.Margin = New-Object System.Windows.Forms.Padding(8, 7, 8, 3)
$buttons.Controls.Add($silentBox)
$tips = New-Object System.Windows.Forms.ToolTip
$tips.SetToolTip($silentBox, "Tools started while this is ticked run with -Silent: they ask nothing, they check and fix what they can.")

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

    Remove-Item -Path $job.OutFile -Force -ErrorAction SilentlyContinue
    $script:Current = $null

    if ($job.ReloadList) {
        Import-ScriptList
    }

    Show-Output $script:Log
    Start-NextJob
})

Import-ScriptList
$timer.Start()
[void]$form.ShowDialog()
$timer.Stop()
$form.Dispose()
