<#
.SYNOPSIS
    Converts a MOSE report (Markdown) to RTF, which Word, LibreOffice and Outlook open.

.DESCRIPTION
    Run by Report.ps1 -OutRTF, or alone on a report already made, e.g. once its executive summary was added.
    It needs no Word. The headings are Word headings (navigation pane, table of contents), the icons are
    coloured symbols, and the graph blocks are bars made of table cells, as the website draws them.

.PARAMETER Path
    The report, e.g. Client_Report_2026-12-08.md.

.PARAMETER OutputPath
    The RTF file. Default: next to the report, with the same name.

.OUTPUTS
    The path of the RTF file.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [string]$Path,

    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'

$Path = (Resolve-Path -LiteralPath $Path).ProviderPath
if ($OutputPath) {
    $OutputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
}
else {
    $OutputPath = [System.IO.Path]::ChangeExtension($Path, '.rtf')
}

# --- Colours and fonts ---

# The colour table, by name; \cfN, \clcbpatN... use the position in it. As on the website.
$colors = [ordered]@{
    Ink = '0B0B0B'; Grey = '52514E'; White = 'FFFFFF'; Navy = '1A2B49'; Teal = '00BEBE'; Zebra = 'EAF8F8'; Border = 'BFDCDC'
    Link = '0563C1'; Code = 'F2F2F2'; Green = '0CA30C'; Orange = 'F4900C'; Yellow = 'FAB219'; Red = 'D03B3B'; Blue = '2A78D6'
    Neutral = '898781'; Used = '00A3A3'; Free = 'DDE4E7'; Met = '4CC24C'; Missed = 'B52A2A'
}
$colorNumber = @{}
$colorTable = ';'
foreach ($name in $colors.Keys) {
    $colorNumber[$name] = $colorNumber.Count + 1
    $hex = $colors[$name]
    $colorTable += '\red{0}\green{1}\blue{2};' -f [Convert]::ToInt32($hex.Substring(0, 2), 16), [Convert]::ToInt32($hex.Substring(2, 2), 16), [Convert]::ToInt32($hex.Substring(4, 2), 16)
}

# \f0 text, \f1 code, \f2 symbols, \f3 other emoji.
$fontTable = '{\f0\fswiss Segoe UI;}{\f1\fmodern Consolas;}{\f2\fnil Segoe UI Symbol;}{\f3\fnil Segoe UI Emoji;}'

# A4, margins of 1.5 cm, in twips (1440 per inch).
$pageShort = 11906
$pageLong = 16838
$margin = 850
$script:Width = $pageShort - 2 * $margin
$script:Landscape = $false

# --- Text ---

# A character as RTF writes it: its number (negative above 32767), and ? for a program that can't show it.
function Get-RtfUnicode {
    param([string]$Text)

    $result = ''
    foreach ($char in $Text.ToCharArray()) {
        $number = [int]$char
        if ($number -gt 32767) { $number -= 65536 }
        $result += '\' + 'u' + $number + '?'
    }
    return $result
}

function Get-RtfSymbol {
    param([int]$CodePoint, [string]$Color)

    return '{\f2\cf' + $colorNumber[$Color] + ' ' + (Get-RtfUnicode ([char]::ConvertFromUtf32($CodePoint))) + '}'
}

# The icons, as a coloured symbol every program shows: by the name of their :shortcode: and by their character.
$check = Get-RtfSymbol 0x2714 'Green'
$cross = Get-RtfSymbol 0x2716 'Red'
$warning = Get-RtfSymbol 0x26A0 'Orange'
$iconNames = @{
    white_check_mark = $check; heavy_check_mark = $check; x = $cross; warning = $warning
    exclamation = Get-RtfSymbol 0x2757 'Red'; question = Get-RtfSymbol 0x2753 'Neutral'; no_entry = Get-RtfSymbol 0x26D4 'Red'
    green_circle = Get-RtfSymbol 0x25CF 'Green'; orange_circle = Get-RtfSymbol 0x25CF 'Orange'; yellow_circle = Get-RtfSymbol 0x25CF 'Orange'
    red_circle = Get-RtfSymbol 0x25CF 'Red'; large_blue_circle = Get-RtfSymbol 0x25CF 'Blue'; white_circle = Get-RtfSymbol 0x25CB 'Neutral'
    large_orange_diamond = Get-RtfSymbol 0x25C6 'Orange'; information_source = Get-RtfSymbol 0x2139 'Blue'
}
$iconChars = @{}
foreach ($pair in @(
        @(0x2705, 'white_check_mark'), @(0x2714, 'white_check_mark'), @(0x274C, 'x'), @(0x26A0, 'warning'), @(0x2757, 'exclamation'),
        @(0x2753, 'question'), @(0x26D4, 'no_entry'), @(0x1F7E2, 'green_circle'), @(0x1F7E0, 'orange_circle'), @(0x1F7E1, 'yellow_circle'),
        @(0x1F534, 'red_circle'), @(0x1F535, 'large_blue_circle'), @(0x26AA, 'white_circle'), @(0x1F536, 'large_orange_diamond'), @(0x2139, 'information_source'))) {
    $iconChars[[char]::ConvertFromUtf32($pair[0])] = $iconNames[$pair[1]]
}
# Parts of an emoji that show nothing: the variation selector and the zero-width joiner.
$invisible = @([string][char]0xFE0F, [string][char]0x200D)

$specialPattern = '[\\{}]|\p{Cs}{2}|[^ -~]'
$specialEvaluator = {
    param($match)
    $value = $match.Value
    if ($value -in '\', '{', '}') { return '\' + $value }
    if ($iconChars.ContainsKey($value)) { return $iconChars[$value] }
    if ($value -in $invisible) { return '' }
    if ($value -eq "`t") { return '\tab ' }
    if ([char]::IsControl($value[0])) { return ' ' }
    if ($value.Length -eq 2) { return '{\f3 ' + (Get-RtfUnicode $value) + '}' }
    return Get-RtfUnicode $value
}

# Plain text: its HTML codes as characters, then everything RTF needs written otherwise.
function ConvertTo-RtfText {
    param([string]$Text)

    if ($Text.Contains('&')) { $Text = [System.Net.WebUtility]::HtmlDecode($Text) }
    if ($Text -notmatch $specialPattern) { return $Text }
    return [regex]::Replace($Text, $specialPattern, [System.Text.RegularExpressions.MatchEvaluator]$specialEvaluator)
}

$inlinePattern = @(
    '(?<tick>`+)(?<code>.+?)(?<!`)\k<tick>(?!`)'
    '\\(?<escape>[*_`#\[\]|~])'
    '!\[(?<image>[^\]]*)\]\([^)]*\)'
    '\[(?<linkText>[^\]]+)\]\((?<link>[^)\s]+)[^)]*\)'
    '(?<break><br\s*/?>)'
    '(?<tag><!--.*?-->|</?[A-Za-z][^<>]*>)'
    '\*\*(?<bold>\S(?:.*?\S)?)\*\*'
    '(?<![*\w])\*(?<italic>[^\s*](?:[^*]*[^\s*])?)\*(?![*\w])'
    '(?<!\w)_(?<italic>[^\s_](?:[^_]*[^\s_])?)_(?!\w)'
    '~~(?<strike>.+?)~~'
    '(?<url>https?://[^\s<>|)\]]+)'
    ':(?<icon>[a-z0-9_]+):'
) -join '|'

function Get-RtfLink {
    param([string]$Url, [string]$Text)

    $target = $Url -replace '[\\{}"]', ''
    return '{\field{\*\fldinst{HYPERLINK "' + $target + '"}}{\fldrslt{\ul\cf' + $colorNumber.Link + ' ' + $Text + '}}}'
}

# The text of a paragraph or cell: bold, italic, code, links, icons...
function ConvertTo-RtfInline {
    param([string]$Text)

    $result = New-Object System.Text.StringBuilder
    $position = 0
    foreach ($match in [regex]::Matches($Text, $inlinePattern)) {
        [void]$result.Append((ConvertTo-RtfText $Text.Substring($position, $match.Index - $position)))
        $position = $match.Index + $match.Length
        $groups = $match.Groups
        $rtf = if ($groups['code'].Success) { '{\f1 ' + (ConvertTo-RtfText $groups['code'].Value) + '}' }
        elseif ($groups['escape'].Success) { ConvertTo-RtfText $groups['escape'].Value }
        elseif ($groups['image'].Success) { ConvertTo-RtfText $groups['image'].Value }
        elseif ($groups['link'].Success) {
            $label = ConvertTo-RtfInline $groups['linkText'].Value
            if ($groups['link'].Value -match '^(https?:|mailto:)') { Get-RtfLink $groups['link'].Value $label } else { $label }
        }
        elseif ($groups['break'].Success) { '\line ' }
        elseif ($groups['tag'].Success) { '' }
        elseif ($groups['bold'].Success) { '{\b ' + (ConvertTo-RtfInline $groups['bold'].Value) + '}' }
        elseif ($groups['italic'].Success) { '{\i ' + (ConvertTo-RtfInline $groups['italic'].Value) + '}' }
        elseif ($groups['strike'].Success) { '{\strike ' + (ConvertTo-RtfInline $groups['strike'].Value) + '}' }
        elseif ($groups['url'].Success) { Get-RtfLink $groups['url'].Value (ConvertTo-RtfText $groups['url'].Value) }
        elseif ($iconNames.ContainsKey($groups['icon'].Value)) { $iconNames[$groups['icon'].Value] }
        else { ConvertTo-RtfText $match.Value }
        [void]$result.Append($rtf)
    }
    [void]$result.Append((ConvertTo-RtfText $Text.Substring($position)))
    return $result.ToString()
}

# The same without any formatting, to know how wide a column must be.
function Get-PlainText {
    param([string]$Text)

    $Text = $Text -replace '\[([^\]]+)\]\([^)]*\)', '$1' -replace '<br\s*/?>', ' ' -replace '<[^<>]*>', '' -replace ':[a-z_]+:', 'xx' -replace '[*`~]', '' -replace '&#?\w+;', 'x'
    return $Text.Trim()
}

# --- The document ---

$document = New-Object System.Text.StringBuilder
function Add-Rtf {
    param([string]$Rtf)
    [void]$document.Append($Rtf).Append("`r`n")
}

# The size (half points), colour and space before and after of each heading level.
$headings = @(
    @{ Size = 40; Color = 'Navy'; Before = 0; After = 200 }
    @{ Size = 30; Color = 'Navy'; Before = 400; After = 140 }
    @{ Size = 25; Color = 'Used'; Before = 300; After = 100 }
    @{ Size = 22; Color = 'Navy'; Before = 220; After = 80 }
    @{ Size = 21; Color = 'Used'; Before = 180; After = 60 }
    @{ Size = 20; Color = 'Grey'; Before = 160; After = 60 }
)
function Get-HeadingFormat {
    param([int]$Level)
    $h = $headings[$Level - 1]
    return '\s' + $Level + '\ql\keepn\sb' + $h.Before + '\sa' + $h.After + '\outlinelevel' + ($Level - 1) + '\b\f0\fs' + $h.Size + '\cf' + $colorNumber[$h.Color]
}

function Add-Heading {
    param([int]$Level, [string]$Text)
    $line = if ($Level -eq 2) { '\brdrb\brdrs\brdrw15\brsp40\brdrcf' + $colorNumber.Teal } else { '' }
    Add-Rtf ('\pard\plain' + (Get-HeadingFormat $Level) + $line + ' ' + (ConvertTo-RtfInline $Text) + '\par')
}

function Add-Paragraph {
    param([string]$Rtf, [string]$Format = '')
    Add-Rtf ('\pard\plain\ql\sa100\f0\fs20\cf' + $colorNumber.Ink + $Format + ' ' + $Rtf + '\par')
}

# Between a table and what follows: without a paragraph, two tables would become one.
function Add-Gap {
    Add-Rtf '\pard\plain\f0\fs12\par'
}

function Set-Orientation {
    param([bool]$Landscape)
    if ($script:Landscape -eq $Landscape) { return }
    $script:Landscape = $Landscape
    $width, $height = if ($Landscape) { $pageLong, $pageShort } else { $pageShort, $pageLong }
    $script:Width = $width - 2 * $margin
    Add-Rtf ('\sect\sectd' + $(if ($Landscape) { '\lndscpsxn' }) + "\pgwsxn$width\pghsxn$height\marglsxn$margin\margrsxn$margin")
}

# --- Tables ---

function Split-TableRow {
    param([string]$Line)
    $Line = $Line.Trim() -replace '^\|', '' -replace '(?<!\\)\|$', ''
    return , @([regex]::Split($Line, '(?<!\\)\|') | ForEach-Object { $_.Trim() })
}

function Test-TableSeparator {
    param([string]$Line)
    return $Line -match '^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$' -and $Line.Contains('|')
}

# The widths of the columns (twips), which fill the page: each gets room for its longest word, then the
# columns with the most text share the rest.
function Get-ColumnWidths {
    param([object[]]$Rows, [int]$Count, [int]$FontSize)

    $perChar = $FontSize * 5.6
    $least = New-Object 'double[]' $Count
    $wanted = New-Object 'double[]' $Count
    for ($c = 0; $c -lt $Count; $c++) {
        $word = 3
        $length = 3
        foreach ($row in $Rows) {
            if ($c -ge $row.Count) { continue }
            $plain = Get-PlainText $row[$c]
            $length = [math]::Max($length, $plain.Length)
            foreach ($part in ($plain -split '[\s-]+')) { $word = [math]::Max($word, $part.Length) }
        }
        $least[$c] = [math]::Min($word, 22) * $perChar + 190
        $wanted[$c] = [math]::Max($least[$c], [math]::Min($length, 60) * $perChar + 190)
    }
    $sumLeast = ($least | Measure-Object -Sum).Sum
    $sumWanted = ($wanted | Measure-Object -Sum).Sum
    $widths = New-Object 'int[]' $Count
    for ($c = 0; $c -lt $Count; $c++) {
        $widths[$c] = if ($sumWanted -le $script:Width) { $wanted[$c] * $script:Width / $sumWanted }
        elseif ($sumLeast -lt $script:Width) { $least[$c] + ($script:Width - $sumLeast) * ($wanted[$c] - $least[$c]) / ($sumWanted - $sumLeast) }
        else { $least[$c] * $script:Width / $sumLeast }
    }
    return , $widths
}

# The word of a status column of an action table, with its dot (see mose-actions).
function Get-StatusRtf {
    param([string]$Text)
    $icon = switch -Regex ((Get-PlainText $Text)) {
        '^(red|rouge|r|critical|high|urgent|ko|nok)$' { $iconNames.red_circle; break }
        '^(orange|amber|o|a|medium|warning|attention|en cours|ongoing|wip)$' { $iconNames.orange_circle; break }
        '^(green|vert|g|v|ok|done|clos|fait|low)$' { $iconNames.green_circle; break }
    }
    return $(if ($icon) { "$icon " }) + (ConvertTo-RtfInline $Text)
}

# $Rows: arrays of cells, the first one the header. $Align: '\ql', '\qc' or '\qr' per column.
function Add-Table {
    param([object[]]$Rows, [string[]]$Align = @(), [int]$StatusColumn = -1)

    $count = ($Rows | ForEach-Object { $_.Count } | Measure-Object -Maximum).Maximum
    $size = if ($count -ge 10) { 13 } elseif ($count -ge 8) { 15 } elseif ($count -ge 6) { 16 } else { 17 }
    $widths = Get-ColumnWidths -Rows $Rows -Count $count -FontSize $size
    $border = '\brdrs\brdrw5\brdrcf' + $colorNumber.Border
    $borders = "\clbrdrt$border\clbrdrl$border\clbrdrb$border\clbrdrr$border"
    $rowStart = '\trowd\trgaph80\trleft0\trkeep\trpaddl80\trpaddr80\trpaddt30\trpaddb30\trpaddfl3\trpaddfr3\trpaddft3\trpaddfb3'

    for ($r = 0; $r -lt $Rows.Count; $r++) {
        $header = $r -eq 0
        $fill = if ($header) { '\clcbpat' + $colorNumber.Teal } elseif ($r % 2 -eq 0) { '\clcbpat' + $colorNumber.Zebra } else { '' }
        $cells = New-Object System.Text.StringBuilder
        [void]$cells.Append($rowStart)
        if ($header) { [void]$cells.Append('\trhdr') }
        $right = 0
        for ($c = 0; $c -lt $count; $c++) {
            $right = if ($c -eq $count - 1) { $script:Width } else { $right + $widths[$c] }
            [void]$cells.Append("\clvertalc$borders$fill\cellx$right")
        }
        [void]$cells.Append("`r`n")
        for ($c = 0; $c -lt $count; $c++) {
            $text = if ($c -lt $Rows[$r].Count) { $Rows[$r][$c] } else { '' }
            $side = if ($c -lt $Align.Count) { $Align[$c] } else { '\ql' }
            $format = if ($header) { '\keepn\b\cf' + $colorNumber.White } else { '\cf' + $colorNumber.Ink }
            $rtf = if ($c -eq $StatusColumn -and -not $header) { Get-StatusRtf $text } else { ConvertTo-RtfInline $text }
            [void]$cells.Append("\pard\plain\intbl$side\f0\fs$size$format $rtf\cell")
        }
        [void]$cells.Append('\row')
        Add-Rtf $cells.ToString()
    }
    Add-Gap
}

# --- Graphs ---

function ConvertTo-Number {
    param([string]$Text)
    $number = 0.0
    if ([double]::TryParse(($Text -replace '[%\s]', '' -replace ',', '.'), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        return $number
    }
    return $null
}

function Format-Number {
    param([double]$Number, [string]$Format = '0.#')
    return $Number.ToString($Format, [Globalization.CultureInfo]::InvariantCulture)
}

# Horizontal bars. $Items: Name, Label (written after the bar) and Parts: the parts of the bar, each with its
# Share (0 to 1 of the whole width) and Color. $Legend: Name and Color.
function Add-Bars {
    param([string]$Title, [object[]]$Items, [object[]]$Legend)

    Add-Rtf ('\pard\plain\keepn\sb80\sa60\b\f0\fs18\cf' + $colorNumber.Ink + ' ' + (ConvertTo-RtfInline $Title) + '\par')
    $nameWidth = [int]($script:Width * 0.34)
    $barWidth = [int]($script:Width * 0.40)
    # White lines above and below keep the bars apart.
    $space = '\brdrs\brdrw40\brdrcf' + $colorNumber.White
    $gaps = "\clbrdrt$space\clbrdrb$space"
    foreach ($item in $Items) {
        $cells = '\trowd\trgaph20\trleft0\trkeep\trrh-270\clvertalc\cellx' + $nameWidth
        $text = '\pard\plain\intbl\qr\ri80\f0\fs15\cf' + $colorNumber.Ink + ' ' + (ConvertTo-RtfInline $item.Name) + '\cell'
        $start = $nameWidth
        foreach ($part in @($item.Parts | Where-Object { $_.Share -gt 0 })) {
            # At least wide enough to be seen.
            $end = [math]::Min($nameWidth + $barWidth, $start + [math]::Max(50, [int]($part.Share * $barWidth)))
            if ($end -le $start) { continue }
            $cells += '\clvertalc' + $gaps + '\clcbpat' + $colorNumber[$part.Color] + '\cellx' + $end
            $text += '\pard\plain\intbl\fs4\cell'
            $start = $end
        }
        if ($start -lt $nameWidth + $barWidth) {
            $cells += '\clvertalc\cellx' + ($nameWidth + $barWidth)
            $text += '\pard\plain\intbl\fs4\cell'
        }
        $cells += '\clvertalc\cellx' + $script:Width
        $text += '\pard\plain\intbl\ql\li80\f0\fs15\cf' + $colorNumber.Grey + ' ' + (ConvertTo-RtfInline $item.Label) + '\cell\row'
        Add-Rtf "$cells`r`n$text"
    }
    $squares = foreach ($entry in $Legend) { (Get-RtfSymbol 0x25A0 $entry.Color) + ' ' + (ConvertTo-RtfText $entry.Name) }
    Add-Rtf ('\pard\plain\qc\sb60\sa160\f0\fs15\cf' + $colorNumber.Grey + ' ' + ($squares -join '   ') + '\par')
}

# A bar of used and free space, yellow over 75 % used and red over 85 %, as on the website.
function New-SpaceItem {
    param([string]$Name, [double]$UsedPercent, [string]$Sizes = '')

    $color = if ($UsedPercent -gt 85) { 'Red' } elseif ($UsedPercent -gt 75) { 'Yellow' } else { 'Used' }
    $label = (Format-Number $UsedPercent '0') + ' % used' + $(if ($Sizes) { " ($Sizes)" })
    return [pscustomobject]@{
        Name = $Name; Label = $(if ($UsedPercent -gt 75) { ":warning: **$label**" } else { $label }); High = $UsedPercent -gt 75
        Parts = @([pscustomobject]@{ Share = $UsedPercent / 100; Color = $color }, [pscustomobject]@{ Share = 1 - $UsedPercent / 100; Color = 'Free' })
    }
}

function Add-SpaceBars {
    param([string]$Title, [object[]]$Items)

    $legend = @([pscustomobject]@{ Name = 'Used'; Color = 'Used' }, [pscustomobject]@{ Name = 'Free'; Color = 'Free' })
    if (@($Items | Where-Object { $_.High }).Count -gt 0) {
        $legend += [pscustomobject]@{ Name = 'Used over 75 %'; Color = 'Yellow' }, [pscustomobject]@{ Name = 'Used over 85 %'; Color = 'Red' }
    }
    Add-Bars -Title $Title -Items $Items -Legend $legend
}

# A size in bytes, or a number in the unit of the graph's title ("Volume (in TB)").
function Format-GraphSize {
    param([double]$Value, [string]$Unit)
    if ($Value -ge 1TB) { return (Format-Number ($Value / 1TB)) + ' TB' }
    if ($Value -ge 1GB) { return (Format-Number ($Value / 1GB)) + ' GB' }
    return ((Format-Number $Value) + " $Unit").Trim()
}

# The name and colour of a kind of job in the legend and after the bars.
function Get-JobStatus {
    param([string]$Name)
    switch -Regex ($Name) {
        'warning|with errors' { return [pscustomobject]@{ Name = 'with warnings'; Color = 'Yellow' } }
        'fail|^error' { return [pscustomobject]@{ Name = 'failed'; Color = 'Red' } }
        'kill' { return [pscustomobject]@{ Name = 'killed'; Color = 'Orange' } }
        'success|complete' { return [pscustomobject]@{ Name = 'completed'; Color = 'Green' } }
    }
    return [pscustomobject]@{ Name = $Name.ToLowerInvariant(); Color = 'Neutral' }
}

# A graph block (its table, the first row the header) as bars; $false when it is not one it can draw.
function Add-Graph {
    param([string]$Type, [object[]]$Rows)

    if ($Rows.Count -lt 2) { return $false }
    $header = $Rows[0]
    $data = @($Rows | Select-Object -Skip 1)

    # One row of free %, a column per disk or datastore.
    if ($Type -eq 'Volbarstacked' -and $data.Count -eq 1) {
        $row = $data[0]
        $items = @(for ($c = 1; $c -lt $header.Count; $c++) {
                $free = if ($c -lt $row.Count) { ConvertTo-Number $row[$c] } else { $null }
                if ($header[$c] -and $null -ne $free -and $free -ge 0 -and $free -le 100) { New-SpaceItem -Name $header[$c] -UsedPercent (100 - $free) }
            })
        if ($items.Count -eq 0) { return $false }
        Add-SpaceBars -Title 'Used space' -Items $items
        return $true
    }

    # A row per volume or workload, with two values: free and used space, or the SLA met and missed.
    if ($Type -in 'NasVolume', 'SLA' -and $header.Count -ge 3) {
        $space = $header[1] -match 'free' -and $header[2] -match 'used'
        $unit = if ($header[0] -match '\(in (\w+)\)') { $Matches[1] } else { '' }
        $items = @(foreach ($row in $data) {
                if ($row.Count -lt 3) { continue }
                $first = ConvertTo-Number $row[1]
                $second = ConvertTo-Number $row[2]
                if ($null -eq $first -or $null -eq $second -or $first + $second -le 0) { continue }
                $total = $first + $second
                if ($space) {
                    New-SpaceItem -Name $row[0] -UsedPercent ($second * 100 / $total) -Sizes ((Format-GraphSize $second $unit) + ' of ' + (Format-GraphSize $total $unit))
                }
                else {
                    $label = "$($row[1]) $($header[1].ToLowerInvariant()), $($row[2]) $($header[2].ToLowerInvariant())"
                    [pscustomobject]@{
                        Name = $row[0]; Label = $(if ($second -gt 0) { "**$label**" } else { $label })
                        Parts = @([pscustomobject]@{ Share = $first / $total; Color = 'Met' }, [pscustomobject]@{ Share = $second / $total; Color = 'Missed' })
                    }
                }
            })
        if ($items.Count -eq 0) { return $false }
        if ($space) {
            Add-SpaceBars -Title $(if ($header[0]) { $header[0] } else { 'Volume capacity' }) -Items $items
        }
        else {
            Add-Bars -Title $header[0] -Items $items -Legend @([pscustomobject]@{ Name = $header[1]; Color = 'Met' }, [pscustomobject]@{ Name = $header[2]; Color = 'Missed' })
        }
        return $true
    }

    # A column per day or month, a row per kind of job.
    if ($Type -eq 'CommVaultJob') {
        $kinds = @(foreach ($row in $data) {
                $status = Get-JobStatus $row[0]
                $values = @(for ($c = 1; $c -lt $header.Count; $c++) { $n = if ($c -lt $row.Count) { ConvertTo-Number $row[$c] } else { $null }; if ($null -eq $n) { 0.0 } else { $n } })
                [pscustomobject]@{ Name = $status.Name; Color = $status.Color; Values = $values; Total = ($values | Measure-Object -Sum).Sum }
            })
        $kinds = @($kinds | Where-Object { $_.Total -gt 0 })
        if ($kinds.Count -eq 0) { return $false }
        $most = 0.0
        for ($c = 0; $c -lt $header.Count - 1; $c++) { $most = [math]::Max($most, (($kinds | ForEach-Object { $_.Values[$c] }) | Measure-Object -Sum).Sum) }
        $items = @(for ($c = 0; $c -lt $header.Count - 1; $c++) {
                $here = @($kinds | Where-Object { $_.Values[$c] -gt 0 })
                $text = @($here | ForEach-Object { $words = (Format-Number $_.Values[$c]) + ' ' + $_.Name; if ($_.Color -eq 'Red') { "**$words**" } else { $words } }) -join ', '
                [pscustomobject]@{
                    Name = $header[$c + 1]; Label = $(if ($text) { $text } else { 'no job' })
                    Parts = @($here | ForEach-Object { [pscustomobject]@{ Share = $_.Values[$c] / $most; Color = $_.Color } })
                }
            })
        Add-Bars -Title $(if ($header[0]) { $header[0] } else { 'Jobs' }) -Items $items -Legend @($kinds | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Color = $_.Color } })
        return $true
    }
    return $false
}

# The rows of a Markdown table as arrays of cells, without its separator line.
function Get-TableRows {
    param([string[]]$Lines)
    return , @(foreach ($line in $Lines) {
            if ($line.Contains('|') -and -not (Test-TableSeparator $line)) { , (Split-TableRow $line) }
        })
}

function Add-CodeBlock {
    param([string]$Type, [string[]]$Lines)

    $rows = @()
    if ($Type -and @($Lines | Where-Object { Test-TableSeparator $_ }).Count -gt 0) { $rows = Get-TableRows $Lines }
    if ($rows.Count -gt 1) {
        if ($Type -eq 'mose-actions') {
            $status = -1
            for ($c = 0; $c -lt $rows[0].Count; $c++) { if ($rows[0][$c] -match '^stat') { $status = $c } }
            Add-Table -Rows $rows -StatusColumn $status
            return
        }
        if (Add-Graph -Type $Type -Rows $rows) { return }
        # Another graph, with more columns than fit: a line per column.
        if ($rows[0].Count -gt 10 -and $rows.Count -le 10) {
            $rows = @(for ($c = 0; $c -lt $rows[0].Count; $c++) { , @($rows | ForEach-Object { if ($c -lt $_.Count) { $_[$c] } else { '' } }) })
        }
        Add-Table -Rows $rows
        return
    }
    $code = @($Lines | ForEach-Object { ConvertTo-RtfText $_ }) -join '\line '
    Add-Rtf ('\pard\plain\ql\sb60\sa120\li120\ri120\cbpat' + $colorNumber.Code + '\f1\fs16\cf' + $colorNumber.Ink + ' ' + $code + '\par')
}

# --- The Markdown, block by block ---

$lines = [System.IO.File]::ReadAllText($Path).TrimStart([char]0xFEFF) -split '\r?\n'
$title = [System.IO.Path]::GetFileNameWithoutExtension($Path)
foreach ($line in $lines) {
    if ($line -match '^#\s+(.+?)\s*$') { $title = $Matches[1]; break }
}

$blockStart = '^\s*(`{3,}|~{3,}|#{1,6}\s|>|\||<!--)|^\s*([-*+]|\d+[.)])\s+\S|^\s*([-*_])(\s*\3){2,}\s*$'
for ($i = 0; $i -lt $lines.Count; $i++) {
    $line = $lines[$i]
    if (-not $line.Trim()) { continue }

    # ``` block: a graph, an action table or code.
    if ($line -match '^\s*(?<fence>`{3,}|~{3,})\s*(?<type>[\w-]*)') {
        $fence = $Matches['fence']
        $type = $Matches['type']
        $block = New-Object System.Collections.Generic.List[string]
        for ($i++; $i -lt $lines.Count -and $lines[$i].Trim() -notmatch ('^' + [regex]::Escape($fence[0]) + '{' + $fence.Length + ',}$'); $i++) { $block.Add($lines[$i]) }
        Add-CodeBlock -Type $type -Lines $block.ToArray()
        continue
    }

    if ($line -match '^\s*(?<level>#{1,6})\s+(?<text>.*?)\s*#*\s*$') {
        Add-Heading -Level $Matches['level'].Length -Text $Matches['text']
        continue
    }

    # The comments that turn the page for the PDF; the others show nothing.
    if ($line -match '^\s*<!--\s*(?<word>.*?)\s*-->\s*$') {
        if ($Matches['word'] -eq 'LANDSCAPE') { Set-Orientation $true }
        elseif ($Matches['word'] -eq 'PORTRAIT') { Set-Orientation $false }
        continue
    }

    if ($line -match '^\s*\|') {
        $block = New-Object System.Collections.Generic.List[string]
        for (; $i -lt $lines.Count -and $lines[$i] -match '^\s*\|'; $i++) { $block.Add($lines[$i]) }
        $i--
        $align = @()
        $separator = @($block | Where-Object { Test-TableSeparator $_ }) | Select-Object -First 1
        if ($separator) {
            $align = @(foreach ($cell in (Split-TableRow $separator)) { if ($cell -match '^:-+:$') { '\qc' } elseif ($cell -match '-:$') { '\qr' } else { '\ql' } })
        }
        $rows = Get-TableRows $block.ToArray()
        if ($rows.Count -gt 0) { Add-Table -Rows $rows -Align $align }
        continue
    }

    if ($line -match '^\s*([-*_])(\s*\1){2,}\s*$') {
        Add-Rtf ('\pard\plain\sa160\brdrb\brdrs\brdrw10\brdrcf' + $colorNumber.Border + '\fs8\par')
        continue
    }

    if ($line -match '^\s*>') {
        $block = New-Object System.Collections.Generic.List[string]
        for (; $i -lt $lines.Count -and $lines[$i] -match '^\s*>\s?(?<text>.*)$'; $i++) { $block.Add($Matches['text'].Trim()) }
        $i--
        Add-Paragraph -Rtf (ConvertTo-RtfInline ($block -join ' ')) -Format ('\li200\brdrl\brdrs\brdrw40\brsp120\brdrcf' + $colorNumber.Teal + '\i')
        continue
    }

    if ($line -match '^(?<indent>\s*)(?<mark>[-*+]|\d+[.)])\s+(?<text>.*)$') {
        $level = [math]::Min(5, [math]::Floor($Matches['indent'].Replace("`t", '    ').Length / 2))
        $mark = if ($Matches['mark'] -match '\d') { $Matches['mark'] } else { '\bullet' }
        $text = $Matches['text'].Trim()
        # The rest of the item, on lines of their own.
        while ($i + 1 -lt $lines.Count -and $lines[$i + 1].Trim() -and $lines[$i + 1] -notmatch $blockStart) {
            $i++
            $text += ' ' + $lines[$i].Trim()
        }
        $left = 320 + 320 * $level
        Add-Paragraph -Rtf ("$mark\tab " + (ConvertTo-RtfInline $text)) -Format "\fi-260\li$left\tx$left\sa50"
        continue
    }

    # A paragraph: up to a blank line or another kind of block. Two spaces at the end of a line end it there.
    $rtf = ConvertTo-RtfInline $line.Trim()
    while ($i + 1 -lt $lines.Count -and $lines[$i + 1].Trim() -and $lines[$i + 1] -notmatch $blockStart) {
        $rtf += if ($lines[$i] -match '\s{2}$') { '\line ' } else { ' ' }
        $i++
        $rtf += ConvertTo-RtfInline $lines[$i].Trim()
    }
    Add-Paragraph -Rtf $rtf
}

# --- The file ---

$titleText = ConvertTo-RtfText (Get-PlainText $title)
$styles = '{\stylesheet{\ql\f0\fs20 Normal;}' + ((1..6 | ForEach-Object { '{' + (Get-HeadingFormat $_) + '\sbasedon0\snext0 heading ' + $_ + ';}' }) -join '') + '}'
$footer = '{\footer\pard\plain\ql\tqr\tx' + ($pageShort - 2 * $margin) + '\f0\fs15\cf' + $colorNumber.Grey + ' ' + $titleText +
'\tab {\field{\*\fldinst PAGE}{\fldrslt 1}} / {\field{\*\fldinst NUMPAGES}{\fldrslt 1}}\par}'
$start = '{\rtf1\ansi\ansicpg1252\deff0\uc1{\fonttbl' + $fontTable + '}{\colortbl' + $colorTable + '}' + $styles + '{\info{\title ' + $titleText + '}}' +
"\paperw$pageShort\paperh$pageLong\margl$margin\margr$margin\margt$margin\margb$margin\sectd\pgwsxn$pageShort\pghsxn$pageLong`r`n$footer`r`n"
[System.IO.File]::WriteAllText($OutputPath, $start + $document.ToString() + '}', [System.Text.Encoding]::ASCII)
$OutputPath
