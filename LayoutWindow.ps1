# The report layout in a window: G in Configure.ps1's menu, or G in the text menu of L. The same
# sections as the text menu, as a tree to arrange (drag them, or the buttons), with the title and
# text of the one selected. Dot-sourced by Configure.ps1, whose functions it uses (Test-LayoutGroup,
# Test-InGroup), with those of helper.ps1. The changes are saved with S, like the rest.

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

# A copy of the sections to edit, so that Cancel leaves them as they were. The servers are the
# configuration's own (Target), not copies.
function Copy-MoseLayoutSections {
    param(
        [System.Collections.Generic.List[object]]$Sections
    )

    $copy = New-Object System.Collections.Generic.List[object]
    foreach ($section in $Sections) {
        $clone = New-MoseSection -Title "$($section.Title)" -Text "$($section.Text)" -Target $section.Target -Table "$($section.Table)" -Hide ([bool]$section.Hide)
        $clone.Children = Copy-MoseLayoutSections $section.Children
        $copy.Add($clone)
    }
    return , $copy
}

# Where a section is: the list that holds it, its index there, and the section of that list ($null
# for the main sections).
function Find-MoseLayoutPlace {
    param(
        [System.Collections.Generic.List[object]]$Sections,
        [object]$Section,
        [object]$Group = $null
    )

    for ($i = 0; $i -lt $Sections.Count; $i++) {
        if ([object]::ReferenceEquals($Sections[$i], $Section)) {
            return [pscustomobject]@{ List = $Sections; Index = $i; Group = $Group }
        }
    }
    foreach ($child in $Sections) {
        if (Test-LayoutGroup $child) {
            $found = Find-MoseLayoutPlace -Sections $child.Children -Section $Section -Group $child
            if ($found) {
                return $found
            }
        }
    }
    return $null
}

# A line of the tree, as the text menu shows it: the heading the report gives it, its title, and
# what it is when the title does not say.
function Get-MoseLayoutNodeText {
    param(
        [object]$Section,
        [int]$Depth,
        [hashtable]$Ui
    )

    $level = $Depth + 2
    $heading = if ($level -le 6) { '#' * $level } else { '**' }
    $text = Get-MoseSectionTitle -Section $Section -Client $Ui.Client -Date $Ui.Date
    if (Test-LayoutGroup $Section) {
        # A section with text is in the report even without servers (a Summary).
        if ($Section.Text) {
            $text += '   (text)'
        }
        elseif ($Section.Children.Count -eq 0) {
            $text += '   (empty, left out of the report)'
        }
    }
    elseif ($Section.Table) {
        $text += if ($Section.Title) { "   ($($MoseInventoryTables[$Section.Table]) table)" } else { '   (table)' }
    }
    elseif ($Section.Title) {
        # A renamed server is also named as configured, to recognise it.
        $text += "   ($($MoseModules[$Section.Target.Module].Label) $(Get-MoseTargetName $Section.Target))"
    }
    return "$heading  $text"
}

function Find-MoseLayoutNode {
    param(
        [System.Windows.Forms.TreeNodeCollection]$Nodes,
        [object]$Section
    )

    foreach ($node in $Nodes) {
        if ([object]::ReferenceEquals($node.Tag, $Section)) {
            return $node
        }
        $found = Find-MoseLayoutNode -Nodes $node.Nodes -Section $Section
        if ($found) {
            return $found
        }
    }
    return $null
}

# Grey for a hidden line and all it holds; checked = in the report.
function Set-MoseLayoutNodeColor {
    param(
        [System.Windows.Forms.TreeNode]$Node,
        [bool]$ParentHidden
    )

    $hidden = $ParentHidden -or [bool]$Node.Tag.Hide
    $Node.ForeColor = if ($hidden) { [System.Drawing.SystemColors]::GrayText } else { [System.Drawing.SystemColors]::WindowText }
    foreach ($child in $Node.Nodes) {
        Set-MoseLayoutNodeColor -Node $child -ParentHidden $hidden
    }
}

function Add-MoseLayoutNodes {
    param(
        [hashtable]$Ui,
        [System.Windows.Forms.TreeNodeCollection]$Nodes,
        [System.Collections.Generic.List[object]]$Sections,
        [int]$Depth
    )

    foreach ($section in $Sections) {
        $node = New-Object System.Windows.Forms.TreeNode (Get-MoseLayoutNodeText -Section $section -Depth $Depth -Ui $Ui)
        $node.Tag = $section
        $node.Checked = -not $section.Hide
        # The tree's font is bold, so that a bold line is not cut: the servers and tables get the regular one.
        if (-not (Test-LayoutGroup $section)) {
            $node.NodeFont = $Ui.RegularFont
        }
        [void]$Nodes.Add($node)
        if (Test-LayoutGroup $section) {
            Add-MoseLayoutNodes -Ui $Ui -Nodes $node.Nodes -Sections $section.Children -Depth ($Depth + 1)
        }
    }
}

# Draws the tree again from the sections, with $Select selected.
function Update-MoseLayoutTree {
    param(
        [hashtable]$Ui,
        [object]$Select
    )

    $Ui.Updating = $true
    try {
        $tree = $Ui.Tree
        $tree.BeginUpdate()
        $tree.Nodes.Clear()
        Add-MoseLayoutNodes -Ui $Ui -Nodes $tree.Nodes -Sections $Ui.Sections -Depth 0
        foreach ($node in $tree.Nodes) {
            Set-MoseLayoutNodeColor -Node $node -ParentHidden $false
        }
        $tree.ExpandAll()
        $tree.EndUpdate()
        $node = if ($Select) { Find-MoseLayoutNode -Nodes $tree.Nodes -Section $Select } else { $null }
        if (-not $node -and $tree.Nodes.Count -gt 0) {
            $node = $tree.Nodes[0]
        }
        $tree.SelectedNode = $node
        if ($node) {
            $node.EnsureVisible()
        }
    }
    finally {
        $Ui.Updating = $false
    }
    Update-MoseLayoutDetails -Ui $Ui
}

# The fields and buttons for the line selected.
function Update-MoseLayoutDetails {
    param(
        [hashtable]$Ui
    )

    # Also run while the tree is drawn again, which must stay "updating" after it.
    $wasUpdating = $Ui.Updating
    $Ui.Updating = $true
    try {
        $node = $Ui.Tree.SelectedNode
        $section = if ($node) { $node.Tag } else { $null }
        $place = if ($section) { Find-MoseLayoutPlace -Sections $Ui.Sections -Section $section } else { $null }
        $isGroup = $section -and (Test-LayoutGroup $section)

        $Ui.TitleBox.Enabled = [bool]$section
        $Ui.TextBox.Enabled = [bool]$isGroup
        $Ui.TitleBox.Text = if ($section) { "$($section.Title)" } else { '' }
        $Ui.TextBox.Text = if ($isGroup) { "$($section.Text)" -replace '\r?\n', "`r`n" } else { '' }
        if (-not $section) {
            $Ui.KindLabel.Text = 'Select a section, server or table in the list.'
            $Ui.TitleHint.Text = ''
            $Ui.TextHint.Text = ''
        }
        elseif ($isGroup) {
            $Ui.KindLabel.Text = "Section: a heading of the report, with the servers, tables and sections in it below."
            $Ui.TitleHint.Text = 'Placeholders: {Client} {Date}. A section needs a title.'
            $Ui.TextHint.Text = 'Written under the section title, before its servers (Markdown: **bold**, - list, | table |). Placeholders: {Client} {Date}.'
        }
        else {
            $Ui.KindLabel.Text = if ($section.Table) { "Table: $($MoseInventoryTables[$section.Table]), made from what the modules read." } else { "Server: $($MoseModules[$section.Target.Module].Label) $(Get-MoseTargetName $section.Target)" }
            $default = Get-MoseSectionTitle -Section (New-MoseSection -Target $section.Target -Table "$($section.Table)") -Client $Ui.Client -Date $Ui.Date
            $placeholders = if ($section.Target) { '{Label} module, {Server} name or address, {Site}, {Client}, {Date}' } else { '{Client}, {Date}' }
            $Ui.TitleHint.Text = "Empty for the default title: $default. Placeholders: $placeholders."
            $Ui.TextHint.Text = 'Text goes in a section: select one, or make one with New section.'
        }

        $Ui.Buttons.Up.Enabled = $place -and $place.Index -gt 0
        $Ui.Buttons.Down.Enabled = $place -and $place.Index -lt $place.List.Count - 1
        $Ui.Buttons.Into.Enabled = $place -and $place.Index -gt 0 -and (Test-LayoutGroup $place.List[$place.Index - 1])
        $Ui.Buttons.Out.Enabled = $place -and $null -ne $place.Group
        $Ui.Buttons.NewInside.Enabled = [bool]$isGroup
        $Ui.Buttons.Remove.Enabled = [bool]$isGroup
    }
    finally {
        $Ui.Updating = $wasUpdating
    }
}

# A change to keep: OK then gives the layout back, no longer the default one.
function Set-MoseLayoutChanged {
    param(
        [hashtable]$Ui
    )

    $Ui.Dirty = $true
    $Ui.Default = $false
}

# Up and Down in its list, Into the section above it (at its end), Out of its section (after it).
function Move-MoseLayoutSection {
    param(
        [hashtable]$Ui,
        [ValidateSet('Up', 'Down', 'Into', 'Out')]
        [string]$Direction
    )

    $node = $Ui.Tree.SelectedNode
    if (-not $node) {
        return
    }
    $section = $node.Tag
    $place = Find-MoseLayoutPlace -Sections $Ui.Sections -Section $section
    $list = $place.List
    $index = $place.Index
    switch ($Direction) {
        'Up' {
            if ($index -eq 0) { return }
            $list.RemoveAt($index)
            $list.Insert($index - 1, $section)
        }
        'Down' {
            if ($index -ge $list.Count - 1) { return }
            $list.RemoveAt($index)
            $list.Insert($index + 1, $section)
        }
        'Into' {
            if ($index -eq 0 -or -not (Test-LayoutGroup $list[$index - 1])) { return }
            $group = $list[$index - 1]
            $list.RemoveAt($index)
            $group.Children.Add($section)
        }
        'Out' {
            if ($null -eq $place.Group) { return }
            $groupPlace = Find-MoseLayoutPlace -Sections $Ui.Sections -Section $place.Group
            $list.RemoveAt($index)
            $groupPlace.List.Insert($groupPlace.Index + 1, $section)
        }
    }
    Set-MoseLayoutChanged -Ui $Ui
    Update-MoseLayoutTree -Ui $Ui -Select $section
}

# Dropped on a section: at its end. On a server or table: before it. Below the list: at the end of
# the report. A section never goes inside itself.
function Move-MoseLayoutSectionTo {
    param(
        [hashtable]$Ui,
        [object]$Section,
        [object]$Target
    )

    if ($Target -and (Test-InGroup -Section $Target -Group $Section)) {
        return
    }
    $place = Find-MoseLayoutPlace -Sections $Ui.Sections -Section $Section
    $place.List.RemoveAt($place.Index)
    if (-not $Target) {
        $Ui.Sections.Add($Section)
    }
    elseif (Test-LayoutGroup $Target) {
        $Target.Children.Add($Section)
    }
    else {
        $targetPlace = Find-MoseLayoutPlace -Sections $Ui.Sections -Section $Target
        $targetPlace.List.Insert($targetPlace.Index, $Section)
    }
    Set-MoseLayoutChanged -Ui $Ui
    Update-MoseLayoutTree -Ui $Ui -Select $Section
}

# A new section after the line selected, in the same list (or inside the section selected), named
# "New section" with its title ready to type.
function Add-MoseLayoutSection {
    param(
        [hashtable]$Ui,
        [switch]$Inside
    )

    $new = New-MoseSection -Title 'New section'
    $node = $Ui.Tree.SelectedNode
    if ($Inside -and $node -and (Test-LayoutGroup $node.Tag)) {
        $node.Tag.Children.Add($new)
    }
    elseif ($node) {
        $place = Find-MoseLayoutPlace -Sections $Ui.Sections -Section $node.Tag
        $place.List.Insert($place.Index + 1, $new)
    }
    else {
        $Ui.Sections.Add($new)
    }
    Set-MoseLayoutChanged -Ui $Ui
    Update-MoseLayoutTree -Ui $Ui -Select $new
    $Ui.TitleBox.Focus() | Out-Null
    $Ui.TitleBox.SelectAll()
}

# Removes the section selected; its servers, tables and sections stay, in its place.
function Remove-MoseLayoutSection {
    param(
        [hashtable]$Ui
    )

    $node = $Ui.Tree.SelectedNode
    if (-not $node -or -not (Test-LayoutGroup $node.Tag)) {
        return
    }
    $section = $node.Tag
    $place = Find-MoseLayoutPlace -Sections $Ui.Sections -Section $section
    $place.List.RemoveAt($place.Index)
    $place.List.InsertRange($place.Index, $section.Children)
    $select = if ($section.Children.Count -gt 0) { $section.Children[0] } elseif ($place.Index -lt $place.List.Count) { $place.List[$place.Index] } elseif ($place.List.Count -gt 0) { $place.List[$place.List.Count - 1] } else { $place.Group }
    Set-MoseLayoutChanged -Ui $Ui
    Update-MoseLayoutTree -Ui $Ui -Select $select
}

# The layout of the window as Configure.ps1 saves it: $null for the default one.
function ConvertTo-MoseWindowLayout {
    param(
        [hashtable]$Ui
    )

    if ($Ui.Default) {
        return $null
    }
    return ConvertTo-Layout -Sections $Ui.Sections -Title $Ui.Title -Unlisted $Ui.Unlisted
}

# Opens the window on these sections. Returns @{ Layout } when OK was pressed after a change ($null
# Layout: the default one), else $null: nothing changed.
function Show-MoseLayoutWindow {
    param(
        [System.Collections.Generic.List[object]]$Sections,
        [string]$Title,
        [string]$Unlisted,
        [string]$Client,
        [object[]]$Targets = @()
    )

    [System.Windows.Forms.Application]::EnableVisualStyles()
    $ui = @{
        Sections = (Copy-MoseLayoutSections $Sections)
        Title    = $Title
        Unlisted = $Unlisted
        Client   = $Client
        Targets  = $Targets
        Date     = Get-Date -Format 'yyyy-MM-dd'
        Dirty    = $false
        Default  = $false
        Updating = $false
        Buttons  = @{}
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Report layout - $Client"
    $form.Size = New-Object System.Drawing.Size(1040, 660)
    $form.MinimumSize = New-Object System.Drawing.Size(800, 480)
    $form.StartPosition = 'CenterScreen'
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $ui.RegularFont = $form.Font
    $ui.Form = $form

    # Docked in reverse order of adding: the split fills what the title and buttons leave.
    $split = New-Object System.Windows.Forms.SplitContainer
    $split.Name = 'Split'
    $split.Dock = 'Fill'
    $form.Controls.Add($split)

    # Left: the sections as a tree, and the buttons that move them.
    $treeHint = New-Object System.Windows.Forms.Label
    $treeHint.Dock = 'Top'
    $treeHint.AutoSize = $false
    $treeHint.Height = 22
    $treeHint.TextAlign = 'MiddleLeft'
    $dragAllowed = [System.Threading.Thread]::CurrentThread.GetApartmentState() -eq [System.Threading.ApartmentState]::STA
    $treeHint.Text = if ($dragAllowed) { 'Checked = in the report. Drag a line onto a section to put it in, onto a line to put it before.' } else { 'Checked = in the report. Move the lines with the buttons below.' }

    $tree = New-Object System.Windows.Forms.TreeView
    $tree.Name = 'Tree'
    $tree.Dock = 'Fill'
    $tree.CheckBoxes = $true
    $tree.HideSelection = $false
    $tree.ShowNodeToolTips = $false
    $tree.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $tree.ItemHeight = 22
    $ui.Tree = $tree

    $moves = New-Object System.Windows.Forms.FlowLayoutPanel
    $moves.Dock = 'Bottom'
    $moves.AutoSize = $true
    $moves.Padding = New-Object System.Windows.Forms.Padding(0, 4, 0, 0)
    foreach ($spec in @(
            @{ Key = 'Up'; Text = 'Up'; Tip = 'Before the line above it, in the same section' },
            @{ Key = 'Down'; Text = 'Down'; Tip = 'After the line below it, in the same section' },
            @{ Key = 'Into'; Text = 'Into the section above'; Tip = 'At the end of the section just above it' },
            @{ Key = 'Out'; Text = 'Out of its section'; Tip = 'Right after the section it is in' })) {
        $button = New-Object System.Windows.Forms.Button
        $button.Name = "Move$($spec.Key)"
        $button.Text = $spec.Text
        $button.AutoSize = $true
        $button.Tag = $spec.Key
        $button.Add_Click({ param($s, $e) Move-MoseLayoutSection -Ui $ui -Direction $s.Tag })
        $moves.Controls.Add($button)
        $ui.Buttons[$spec.Key] = $button
    }
    $split.Panel1.Controls.Add($tree)
    $split.Panel1.Controls.Add($moves)
    $split.Panel1.Controls.Add($treeHint)
    $split.Panel1.Padding = New-Object System.Windows.Forms.Padding(8, 4, 4, 8)

    # Right: what the line selected is, its title, and a section's text.
    $details = New-Object System.Windows.Forms.TableLayoutPanel
    $details.Dock = 'Fill'
    $details.ColumnCount = 1
    $details.RowCount = 7
    $details.Padding = New-Object System.Windows.Forms.Padding(4, 4, 8, 8)
    [void]$details.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    foreach ($row in 0..6) {
        $style = if ($row -eq 5) { New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100) } else { New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize) }
        [void]$details.RowStyles.Add($style)
    }
    $newLabel = {
        param([string]$Text, [bool]$Bold = $false, [bool]$Dim = $false)
        $label = New-Object System.Windows.Forms.Label
        $label.Text = $Text
        $label.AutoSize = $true
        $label.MaximumSize = New-Object System.Drawing.Size(460, 0)
        $label.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 2)
        if ($Bold) { $label.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold) }
        if ($Dim) { $label.ForeColor = [System.Drawing.SystemColors]::GrayText }
        $label
    }
    $ui.KindLabel = & $newLabel '' $true
    $ui.KindLabel.Name = 'Kind'
    $ui.TitleBox = New-Object System.Windows.Forms.TextBox
    $ui.TitleBox.Name = 'SectionTitle'
    $ui.TitleBox.Dock = 'Fill'
    $ui.TitleHint = & $newLabel '' $false $true
    $ui.TextBox = New-Object System.Windows.Forms.TextBox
    $ui.TextBox.Name = 'SectionText'
    $ui.TextBox.Multiline = $true
    $ui.TextBox.AcceptsReturn = $true
    $ui.TextBox.AcceptsTab = $true
    $ui.TextBox.ScrollBars = 'Vertical'
    $ui.TextBox.Dock = 'Fill'
    $ui.TextBox.Font = New-Object System.Drawing.Font('Consolas', 9)
    $ui.TextHint = & $newLabel '' $false $true
    $details.Controls.Add($ui.KindLabel, 0, 0)
    $details.Controls.Add((& $newLabel 'Title in the report'), 0, 1)
    $details.Controls.Add($ui.TitleBox, 0, 2)
    $details.Controls.Add($ui.TitleHint, 0, 3)
    $details.Controls.Add((& $newLabel 'Text of the section'), 0, 4)
    $details.Controls.Add($ui.TextBox, 0, 5)
    $details.Controls.Add($ui.TextHint, 0, 6)
    $split.Panel2.Controls.Add($details)

    # Top: the report title.
    $top = New-Object System.Windows.Forms.TableLayoutPanel
    $top.Dock = 'Top'
    $top.AutoSize = $true
    $top.ColumnCount = 3
    $top.Padding = New-Object System.Windows.Forms.Padding(8, 8, 8, 0)
    [void]$top.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$top.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$top.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $reportTitleLabel = & $newLabel 'Report title (#)'
    $reportTitleLabel.Margin = New-Object System.Windows.Forms.Padding(0, 6, 6, 0)
    $reportTitle = New-Object System.Windows.Forms.TextBox
    $reportTitle.Name = 'ReportTitle'
    $reportTitle.Dock = 'Fill'
    $reportTitle.Text = if ($Title) { $Title } else { $MoseDefaultReportTitle }
    $reportTitleHint = & $newLabel "{Client} {Date}. Empty for the default: $MoseDefaultReportTitle" $false $true
    $reportTitleHint.Margin = New-Object System.Windows.Forms.Padding(6, 6, 0, 0)
    $top.Controls.Add($reportTitleLabel, 0, 0)
    $top.Controls.Add($reportTitle, 1, 0)
    $top.Controls.Add($reportTitleHint, 2, 0)
    $form.Controls.Add($top)

    # Bottom: new and removed sections, the default layout, the preview; OK and Cancel.
    $bottom = New-Object System.Windows.Forms.TableLayoutPanel
    $bottom.Dock = 'Bottom'
    $bottom.AutoSize = $true
    $bottom.ColumnCount = 2
    $bottom.Padding = New-Object System.Windows.Forms.Padding(8, 0, 8, 8)
    [void]$bottom.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$bottom.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $actions = New-Object System.Windows.Forms.FlowLayoutPanel
    $actions.Dock = 'Fill'
    $actions.AutoSize = $true
    $closing = New-Object System.Windows.Forms.FlowLayoutPanel
    $closing.AutoSize = $true
    $closing.WrapContents = $false
    $closing.FlowDirection = 'RightToLeft'
    $addButton = {
        param([System.Windows.Forms.FlowLayoutPanel]$Panel, [string]$Name, [string]$Text, [scriptblock]$OnClick)
        $button = New-Object System.Windows.Forms.Button
        $button.Name = $Name
        $button.Text = $Text
        $button.AutoSize = $true
        $button.Add_Click($OnClick)
        $Panel.Controls.Add($button)
        $button
    }
    [void](& $addButton $actions 'NewSection' 'New section' { Add-MoseLayoutSection -Ui $ui })
    $ui.Buttons.NewInside = & $addButton $actions 'NewSubsection' 'New section inside' { Add-MoseLayoutSection -Ui $ui -Inside }
    $ui.Buttons.Remove = & $addButton $actions 'RemoveSection' 'Remove section' { Remove-MoseLayoutSection -Ui $ui }
    [void](& $addButton $actions 'DefaultLayout' 'Default layout' {
            $answer = [System.Windows.Forms.MessageBox]::Show("Go back to the default layout: $MoseInventoryTitle, Hardware, Operating systems, Virtualization and storage, Backup, Databases?", 'Report layout', 'YesNo', 'Question')
            if ($answer -ne 'Yes') { return }
            $ui.Sections = Get-MoseReportSections -Layout $null -Targets $ui.Targets
            $ui.Title = ''
            $ui.Unlisted = ''
            $ui.Updating = $true
            $ui.ReportTitle.Text = $MoseDefaultReportTitle
            $ui.Updating = $false
            Update-MoseLayoutTree -Ui $ui
            $ui.Dirty = $true
            $ui.Default = $true
        })
    [void](& $addButton $actions 'Preview' 'Preview with sample data' {
            # This layout, saved or not, with sample data instead of the servers' own: opened in Notepad.
            $ui.Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
            try {
                $preview = [pscustomobject]@{ Client = $ui.Client; Targets = $ui.Targets; Layout = (ConvertTo-MoseWindowLayout -Ui $ui) }
                & (Join-Path $PSScriptRoot 'Report.ps1') -DryRun -Config $preview | Out-Null
            }
            catch {
                [System.Windows.Forms.MessageBox]::Show("The preview failed: $($_.Exception.Message)", 'Report layout', 'OK', 'Warning') | Out-Null
            }
            finally {
                $ui.Form.Cursor = [System.Windows.Forms.Cursors]::Default
            }
        })
    $cancel = & $addButton $closing 'Cancel' 'Cancel' { }
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $ok = & $addButton $closing 'OK' 'OK' { }
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.CancelButton = $cancel
    $bottom.Controls.Add($actions, 0, 0)
    $bottom.Controls.Add($closing, 1, 0)
    $form.Controls.Add($bottom)
    $ui.ReportTitle = $reportTitle

    # Every change goes straight to the sections; OK keeps them, Cancel leaves the layout as it was.
    $reportTitle.Add_TextChanged({
            if ($ui.Updating) { return }
            $value = $ui.ReportTitle.Text.Trim()
            $ui.Title = if (-not $value -or $value -eq $MoseDefaultReportTitle) { '' } else { $value }
            Set-MoseLayoutChanged -Ui $ui
        })
    $ui.TitleBox.Add_TextChanged({
            if ($ui.Updating -or -not $ui.Tree.SelectedNode) { return }
            $node = $ui.Tree.SelectedNode
            $value = $ui.TitleBox.Text.Trim()
            # A section keeps its title until another is typed.
            if ((Test-LayoutGroup $node.Tag) -and -not $value) { return }
            $node.Tag.Title = $value
            $node.Text = Get-MoseLayoutNodeText -Section $node.Tag -Depth $node.Level -Ui $ui
            Set-MoseLayoutChanged -Ui $ui
        })
    $ui.TextBox.Add_TextChanged({
            if ($ui.Updating -or -not $ui.Tree.SelectedNode -or -not (Test-LayoutGroup $ui.Tree.SelectedNode.Tag)) { return }
            $node = $ui.Tree.SelectedNode
            # With Windows line ends, as the text menu writes it.
            $node.Tag.Text = $ui.TextBox.Text.Trim()
            $node.Text = Get-MoseLayoutNodeText -Section $node.Tag -Depth $node.Level -Ui $ui
            Set-MoseLayoutChanged -Ui $ui
        })
    $tree.Add_AfterSelect({ Update-MoseLayoutDetails -Ui $ui })
    $tree.Add_AfterCheck({
            param($s, $e)
            if ($ui.Updating) { return }
            $e.Node.Tag.Hide = -not $e.Node.Checked
            $parentHidden = $false
            for ($parent = $e.Node.Parent; $parent; $parent = $parent.Parent) {
                if ($parent.Tag.Hide) { $parentHidden = $true }
            }
            Set-MoseLayoutNodeColor -Node $e.Node -ParentHidden $parentHidden
            Set-MoseLayoutChanged -Ui $ui
        })
    # Dragging needs a single-threaded apartment, which Windows PowerShell has and PowerShell 7 may not:
    # without it, the buttons move the lines.
    if ($dragAllowed) {
        $tree.AllowDrop = $true
        $tree.Add_ItemDrag({
                param($s, $e)
                $ui.Tree.SelectedNode = $e.Item
                [void]$ui.Tree.DoDragDrop($e.Item, [System.Windows.Forms.DragDropEffects]::Move)
            })
        $tree.Add_DragOver({
                param($s, $e)
                $dragged = $e.Data.GetData([System.Windows.Forms.TreeNode])
                $target = $ui.Tree.GetNodeAt($ui.Tree.PointToClient((New-Object System.Drawing.Point($e.X, $e.Y))))
                $allowed = $dragged -and (-not $target -or -not (Test-InGroup -Section $target.Tag -Group $dragged.Tag))
                $e.Effect = if ($allowed) { [System.Windows.Forms.DragDropEffects]::Move } else { [System.Windows.Forms.DragDropEffects]::None }
                if ($target) { $ui.Tree.SelectedNode = $target }
            })
        $tree.Add_DragDrop({
                param($s, $e)
                $dragged = $e.Data.GetData([System.Windows.Forms.TreeNode])
                $target = $ui.Tree.GetNodeAt($ui.Tree.PointToClient((New-Object System.Drawing.Point($e.X, $e.Y))))
                if ($dragged) {
                    Move-MoseLayoutSectionTo -Ui $ui -Section $dragged.Tag -Target $(if ($target) { $target.Tag } else { $null })
                }
            })
    }
    $form.Add_FormClosing({
            param($s, $e)
            if ($ui.Form.DialogResult -ne [System.Windows.Forms.DialogResult]::OK -and $ui.Dirty) {
                $answer = [System.Windows.Forms.MessageBox]::Show('Close without keeping the changes to the layout?', 'Report layout', 'YesNo', 'Question')
                if ($answer -ne 'Yes') { $e.Cancel = $true }
            }
        })

    $ui.Split = $split
    # Once the window has its size: the tree gets a bit more than half of it.
    $form.Add_Shown({ $ui.Split.SplitterDistance = [math]::Max(300, [int]($ui.Split.Width * 0.56)) })
    Update-MoseLayoutTree -Ui $ui
    try {
        $result = $form.ShowDialog()
    }
    finally {
        $form.Dispose()
    }
    if ($result -eq [System.Windows.Forms.DialogResult]::OK -and $ui.Dirty) {
        return [pscustomobject]@{ Layout = (ConvertTo-MoseWindowLayout -Ui $ui) }
    }
    return $null
}
