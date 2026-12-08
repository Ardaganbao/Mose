[CmdletBinding()]
param(
    # The skills to install, as their folder names under skills\ (e.g. health-check-summary). All of them by default.
    [Parameter()]
    [string[]]$Name = @(),

    # Where Claude reads the skills of this Windows user.
    [Parameter()]
    [string]$Destination = (Join-Path $HOME ".claude\skills"),

    # The other way round, in the developer's clone: copy the installed skills back into skills\ here,
    # e.g. after changing a skill in Claude, so the change can be committed and reach the other computers.
    [Parameter()]
    [switch]$Collect,

    # Also open the claude.ai Skills page and the folder of the packages, to upload them there
    # (.\Start.ps1 -Skills does). The packages are written in any case.
    [Parameter()]
    [switch]$OpenUpload,

    # Also connect Claude Code to the report site, so Claude reads the reports there through MCP
    # (.\Start.ps1 -Skills does): asks for the WordPress sign-in when none is stored, registers the
    # site's MCP server for this Windows user and checks the sign-in.
    [Parameter()]
    [switch]$ReportSite
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

# The skills as they are in the repository, one folder per skill (its SKILL.md and the files it reads).
$Source = Join-Path $PSScriptRoot "skills"

# The packages to upload to claude.ai, one .zip per skill: the Claude app's chats and Cowork read the
# skills of the claude.ai account, not the folder above, which only Claude Code and local sessions read.
$UploadFolder = Join-Path $PSScriptRoot "skills-upload"
$UploadPage = "https://claude.ai/customize/skills"
# claude.ai refuses a skill whose description is longer.
$MaxDescription = 200

# A replaced copy is kept here, outside the skills folder: Claude would read a copy left inside it
# as a second skill with the same name.
$BackupRoot = Join-Path (Split-Path -Parent $Destination) "skills-backup"

# The files of a skill folder, by their path inside it, with their hash. The paths are built folder by
# folder: the same folder can be named C:\Users\DAMIEN~1 or C:\Users\DamienGrassone, so cutting the
# folder's own path off each file's full path could cut at the wrong place.
function Get-SkillFiles {
    param(
        [string]$Folder,
        [string]$Prefix = ""
    )

    $files = @{}
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) {
        return $files
    }

    foreach ($item in @(Get-ChildItem -LiteralPath $Folder)) {
        $relative = $Prefix + $item.Name
        if ($item.PSIsContainer) {
            $inner = Get-SkillFiles -Folder $item.FullName -Prefix "$relative\"
            foreach ($key in $inner.Keys) {
                $files[$key] = $inner[$key]
            }
        }
        else {
            $files[$relative] = (Get-FileHash -LiteralPath $item.FullName).Hash
        }
    }
    return $files
}

# Makes the folder To the same as the folder From: copies the new and changed files and removes
# the files From doesn't have. Returns the changes, e.g. "changed: SKILL.md".
function Sync-SkillFolder {
    param(
        [string]$From,
        [string]$To
    )

    $fromFiles = Get-SkillFiles -Folder $From
    $toFiles = Get-SkillFiles -Folder $To
    $changes = @()

    foreach ($path in ($fromFiles.Keys | Sort-Object)) {
        if (-not $toFiles.ContainsKey($path)) {
            $changes += "added: $path"
        }
        elseif ($toFiles[$path] -ne $fromFiles[$path]) {
            $changes += "changed: $path"
        }
        else {
            continue
        }

        $target = Join-Path $To $path
        $targetFolder = Split-Path -Parent $target
        if (-not (Test-Path -LiteralPath $targetFolder)) {
            New-Item -ItemType Directory -Path $targetFolder -Force | Out-Null
        }
        Copy-Item -LiteralPath (Join-Path $From $path) -Destination $target -Force
    }

    foreach ($path in ($toFiles.Keys | Sort-Object)) {
        if (-not $fromFiles.ContainsKey($path)) {
            Remove-Item -LiteralPath (Join-Path $To $path) -Force
            $changes += "removed: $path"
        }
    }

    # Folders emptied by the removals, deepest first.
    if (Test-Path -LiteralPath $To) {
        Get-ChildItem -LiteralPath $To -Directory -Recurse |
            Sort-Object { $_.FullName.Length } -Descending |
            Where-Object { -not (Get-ChildItem -LiteralPath $_.FullName -Force) } |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force }
    }

    return $changes
}

if (-not (Test-Path -LiteralPath $Source -PathType Container)) {
    if (-not $Collect) {
        throw "No skills folder next to this script ($Source). Download the skills with: .\Start.ps1 -Skills"
    }
    New-Item -ItemType Directory -Path $Source -Force | Out-Null
}

# The skills to handle: those named, or every skill of the repository.
$available = @(Get-ChildItem -LiteralPath $Source -Directory | Where-Object {
        Test-Path -LiteralPath (Join-Path $_.FullName "SKILL.md") -PathType Leaf
    } | ForEach-Object { $_.Name })
$skills = $available
if ($Name.Count -gt 0) {
    # -Collect may bring a skill made in Claude into the repository for the first time.
    $unknown = @($Name | Where-Object { $available -notcontains $_ })
    if ($unknown.Count -gt 0 -and -not $Collect) {
        throw "Not a skill of this repository: $($unknown -join ', '). The skills are: $($available -join ', ')."
    }
    $skills = $Name
}

# A file of skills\ that updater.config.json doesn't list is never downloaded by the other computers.
function Test-SkillsListed {
    $configPath = Join-Path $PSScriptRoot "updater.config.json"
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        return
    }

    $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    $listed = @()
    if ($config.PSObject.Properties['Skills']) {
        $listed = @($config.Skills | ForEach-Object { $_ -replace '/', '\' })
    }
    foreach ($skill in $skills) {
        foreach ($path in ((Get-SkillFiles -Folder (Join-Path $Source $skill)).Keys | Sort-Object)) {
            if ($listed -notcontains "skills\$skill\$path") {
                Write-Warning "skills\$skill\$path is not listed under Skills in updater.config.json, so the other computers won't get it."
            }
        }
    }
}

if ($Collect) {
    foreach ($skill in $skills) {
        $installed = Join-Path $Destination $skill
        if (-not (Test-Path -LiteralPath (Join-Path $installed "SKILL.md") -PathType Leaf)) {
            Write-Warning "$skill is not installed in $Destination, nothing to collect."
            continue
        }

        $changes = @(Sync-SkillFolder -From $installed -To (Join-Path $Source $skill))
        if ($changes.Count -eq 0) {
            Write-Host "${skill}: the repository already has the installed version."
        }
        else {
            Write-Host "${skill}: copied into skills\$skill ($($changes -join ', ')). Commit and push it so the other computers get it." -ForegroundColor Green
        }
    }
    Test-SkillsListed
    return
}

Test-SkillsListed

New-Item -ItemType Directory -Path $Destination -Force | Out-Null
$stamp = Get-Date -Format "yyyy-MM-dd_HHmmss"

foreach ($skill in $skills) {
    $from = Join-Path $Source $skill
    $to = Join-Path $Destination $skill
    $existing = Get-SkillFiles -Folder $to

    if ($existing.Count -eq 0) {
        $changes = @(Sync-SkillFolder -From $from -To $to)
        Write-Host "${skill}: installed in $to ($($changes.Count) files)." -ForegroundColor Green
        continue
    }

    # Same files with the same content: nothing to do, and no backup.
    $wanted = Get-SkillFiles -Folder $from
    $same = $wanted.Count -eq $existing.Count -and
        @($wanted.Keys | Where-Object { -not $existing.ContainsKey($_) -or $existing[$_] -ne $wanted[$_] }).Count -eq 0
    if ($same) {
        Write-Host "${skill}: up to date."
        continue
    }

    # The installed copy may hold changes made in Claude that aren't in the repository yet: keep it.
    $backup = Join-Path $BackupRoot "${skill}_$stamp"
    New-Item -ItemType Directory -Path $BackupRoot -Force | Out-Null
    Copy-Item -LiteralPath $to -Destination $backup -Recurse -Force

    $changes = @(Sync-SkillFolder -From $from -To $to)
    Write-Host "${skill}: updated ($($changes -join ', '))." -ForegroundColor Green
    Write-Host "  The previous copy is in $backup" -ForegroundColor DarkGray
}

Write-Host "Claude reads the skills when a new session starts." -ForegroundColor DarkGray

# The description in a SKILL.md's header, or $null.
function Get-SkillDescription {
    param([string]$Folder)

    $text = [System.IO.File]::ReadAllText((Join-Path $Folder "SKILL.md"))
    if ($text -match '(?s)^\uFEFF?---\r?\n(?<header>.*?)\r?\n---' -and $Matches['header'] -match '(?m)^description:\s*(?<text>.*?)\s*$') {
        return $Matches['text'].Trim('"', "'")
    }
    return $null
}

# A skill as claude.ai takes it: a .zip with the skill's folder at its top level (<skill>/SKILL.md),
# with / between folders (Compress-Archive of Windows PowerShell writes \, which other systems misread).
function New-SkillPackage {
    param([string]$Skill)

    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $folder = Join-Path $Source $Skill
    $zipPath = Join-Path $UploadFolder "$Skill.zip"
    if (Test-Path -LiteralPath $zipPath) {
        Remove-Item -LiteralPath $zipPath -Force
    }
    $zip = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($path in ((Get-SkillFiles -Folder $folder).Keys | Sort-Object)) {
            $entry = "$Skill/" + ($path -replace '\\', '/')
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, (Join-Path $folder $path), $entry)
        }
    }
    finally {
        $zip.Dispose()
    }
    return $zipPath
}

New-Item -ItemType Directory -Path $UploadFolder -Force | Out-Null
$packages = @()
foreach ($skill in $skills) {
    $description = Get-SkillDescription -Folder (Join-Path $Source $skill)
    if (-not $description) {
        Write-Warning "${skill}: its SKILL.md has no description, which claude.ai requires. Not packaged."
        continue
    }
    if ($description.Length -gt $MaxDescription) {
        Write-Warning "${skill}: its description has $($description.Length) characters; claude.ai takes $MaxDescription at most. Not packaged: shorten it in skills\$skill\SKILL.md."
        continue
    }
    $packages += New-SkillPackage -Skill $skill
}

if ($packages.Count -gt 0) {
    Write-Host ""
    Write-Host "For the Claude app (chats, Cowork) and claude.ai, upload the package to your account:" -ForegroundColor Cyan
    $packages | ForEach-Object { Write-Host "  $_" }
    Write-Host "  at $UploadPage (Upload skill, or the ... menu of the skill to replace it with a new version)." -ForegroundColor DarkGray
    Write-Host "  Claude Code signed in with the same account gets it too. Upload it again after each change of the skill." -ForegroundColor DarkGray
}

# ---------------------------------------------------------------------------------------------------------
# The report site for Claude (-ReportSite): the reports are private posts of the WordPress site, which Claude
# reads through the site's WordPress MCP Adapter server, with the abilities of the mose-wordpress plugin
# (ardareport/list-reports, ardareport/get-report).
# ---------------------------------------------------------------------------------------------------------

# The name Claude shows for the server, and its address. The site uses plain permalinks: there,
# /wp-json/mcp/mcp-adapter-default-server gives the home page, and ?rest_route= the server.
$ReportSiteName = "mose-reports"
$ReportSiteUrl = "https://gi.grassone.be/?rest_route=/mcp/mcp-adapter-default-server"

# The WordPress sign-in, an application password, encrypted with DPAPI for this Windows user on this computer
# (Export-Clixml, like Start.ps1's github-token.xml), and the script Claude Code runs to make the Authorization
# header from it (headersHelper). So the password is in neither Claude's config nor the repository, and an
# environment variable holding it isn't needed.
$ReportSiteFolder = Join-Path $HOME ".claude\mose-reports"
$ReportSiteLoginPath = Join-Path $ReportSiteFolder "wordpress-login.xml"
$ReportSiteHelperPath = Join-Path $ReportSiteFolder "headers.ps1"
# Forward slashes: Claude Code runs the command in a shell, which may be cmd.exe or Git Bash.
$ReportSiteHelperCommand = 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + ($ReportSiteHelperPath -replace '\\', '/') + '"'

# Claude Code's config of this Windows user: a server under its mcpServers (user scope) is in every session.
$ClaudeConfigPath = if ($env:CLAUDE_CONFIG_DIR) { Join-Path $env:CLAUDE_CONFIG_DIR ".claude.json" } else { Join-Path $HOME ".claude.json" }

$ReportSiteHelper = @'
# Written by Install-Skills.ps1 of MOSE (.\Start.ps1 -Skills), and written again by each run of it.
# Claude Code runs it (headersHelper of the mose-reports MCP server in .claude.json) to get the Authorization
# header of the report site. The WordPress application password stays encrypted in wordpress-login.xml (DPAPI):
# only this Windows user on this computer can read it.
$ErrorActionPreference = "Stop"
$login = Import-Clixml -LiteralPath (Join-Path $PSScriptRoot "wordpress-login.xml")
$pair = $login.UserName + ":" + $login.GetNetworkCredential().Password
[Console]::Out.Write('{"Authorization":"Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($pair)) + '"}')
'@

# A value as a JSON string, quotes included.
function ConvertTo-JsonText {
    param([string]$Value)

    $escaped = $Value.Replace('\', '\\').Replace('"', '\"')
    $escaped = [regex]::Replace($escaped, '[\x00-\x1f]', { param($m) '\u{0:x4}' -f [int][char]$m.Value })
    return '"' + $escaped + '"'
}

# The members of the JSON object whose "{" is at $Open in $Text: each one's name (as written between its
# quotes) and where its value starts and ends, and where the object's "}" is. The text is read, not converted:
# .claude.json can hold keys that differ only by case (c:/Users/... and C:/Users/... under projects), which
# ConvertFrom-Json of Windows PowerShell refuses and which converting the file back would merge. Changing only
# the span of one value leaves the rest of the file as it is, byte for byte.
function Get-JsonObjectMembers {
    param(
        [string]$Text,
        [int]$Open
    )

    # Strings, and the characters that give the structure; numbers, true, false and null sit between them.
    $token = [regex]'"(?:[^"\\]|\\.)*"|[{}\[\]:,]'
    $members = New-Object System.Collections.Generic.List[object]
    $state = "name"
    $depth = 0
    $memberName = $null
    $valueStart = -1

    $match = $token.Match($Text, $Open + 1)
    while ($match.Success) {
        $value = $match.Value
        if ($state -eq "name") {
            if ($value -eq "}") {
                return [pscustomobject]@{ Members = $members.ToArray(); Close = $match.Index }
            }
            if ($value[0] -ne '"') {
                throw "Unexpected '$value' at character $($match.Index) of the JSON text."
            }
            $memberName = $value.Substring(1, $value.Length - 2)
            $state = "colon"
        }
        elseif ($state -eq "colon") {
            if ($value -ne ":") {
                throw "Unexpected '$value' at character $($match.Index) of the JSON text."
            }
            $valueStart = $match.Index + 1
            $state = "value"
        }
        elseif ($value -eq "{" -or $value -eq "[") {
            $depth++
        }
        elseif (($value -eq "}" -or $value -eq "]") -and $depth -gt 0) {
            $depth--
        }
        elseif ($depth -eq 0 -and ($value -eq "," -or $value -eq "}")) {
            $start = $valueStart
            while ($start -lt $match.Index -and [char]::IsWhiteSpace($Text[$start])) { $start++ }
            $end = $match.Index
            while ($end -gt $start -and [char]::IsWhiteSpace($Text[$end - 1])) { $end-- }
            $members.Add([pscustomobject]@{ Name = $memberName; ValueStart = $start; ValueEnd = $end })
            if ($value -eq "}") {
                return [pscustomobject]@{ Members = $members.ToArray(); Close = $match.Index }
            }
            $state = "name"
        }
        $match = $match.NextMatch()
    }
    throw "The JSON text ends before the object that starts at character $Open is closed."
}

# The JSON text read as dictionaries whose keys keep their case, e.g. to check a changed .claude.json before
# writing it: JavaScriptSerializer in Windows PowerShell, ConvertFrom-Json -AsHashtable in PowerShell 7.
function ConvertFrom-JsonText {
    param([string]$Text)

    if ($PSVersionTable.PSVersion.Major -ge 6) {
        return (ConvertFrom-Json -InputObject $Text -AsHashtable)
    }
    Add-Type -AssemblyName System.Web.Extensions
    $serializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $serializer.MaxJsonLength = [int]::MaxValue
    $serializer.RecursionLimit = 1000
    return $serializer.DeserializeObject($Text)
}

# Whether a dictionary read by ConvertFrom-JsonText has $Key, with its case.
function Test-DictionaryKey {
    param($Dictionary, [string]$Key)

    if ($Dictionary -isnot [System.Collections.IDictionary]) {
        return $false
    }
    # Dictionary has ContainsKey; an ordered hashtable only Contains.
    if ($Dictionary.PSObject.Methods["ContainsKey"]) {
        return $Dictionary.ContainsKey($Key)
    }
    return $Dictionary.Contains($Key)
}

# The value of $Key in a dictionary read by ConvertFrom-JsonText, or $null.
function Get-DictionaryValue {
    param($Dictionary, [string]$Key)

    if (Test-DictionaryKey -Dictionary $Dictionary -Key $Key) {
        return $Dictionary[$Key]
    }
    return $null
}

# Adds the server $Name to mcpServers in Claude Code's config, or replaces its entry when it differs, and changes
# nothing else in the file. A copy of the file goes to $BackupFolder first. Returns "added", "updated" or
# "unchanged".
function Set-ClaudeMcpServer {
    param(
        [string]$Path,
        [string]$Name,
        [System.Collections.Specialized.OrderedDictionary]$Entry,
        [string]$BackupFolder
    )

    for ($attempt = 1; ; $attempt++) {
        $exists = Test-Path -LiteralPath $Path -PathType Leaf
        $text = if ($exists) { [System.IO.File]::ReadAllText($Path) } else { "" }
        $newLine = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }

        # The entry as Claude Code writes it, two spaces per level, its name four spaces in.
        $lines = @($Entry.Keys | ForEach-Object { "      " + (ConvertTo-JsonText $_) + ": " + (ConvertTo-JsonText $Entry[$_]) })
        $member = "    " + (ConvertTo-JsonText $Name) + ": {" + $newLine + ($lines -join ",$newLine") + $newLine + "    }"
        $servers = "{" + $newLine + $member + $newLine + "  }"

        $result = "added"
        if (-not $text.Trim()) {
            $newText = "{" + $newLine + '  "mcpServers": ' + $servers + $newLine + "}" + $newLine
        }
        else {
            $open = $text.IndexOf("{")
            if ($open -lt 0 -or $text.Substring(0, $open).Trim()) {
                throw "$Path is not a JSON object."
            }
            $top = Get-JsonObjectMembers -Text $text -Open $open
            # Like Claude Code (JavaScript's JSON.parse), the last one counts when a name is there twice.
            $serversMember = @($top.Members | Where-Object { $_.Name -ceq "mcpServers" }) | Select-Object -Last 1

            if (-not $serversMember) {
                if ($top.Members.Count -eq 0) {
                    $newText = $text.Substring(0, $open + 1) + $newLine + '  "mcpServers": ' + $servers + $newLine + $text.Substring($top.Close)
                }
                else {
                    $at = $top.Members[-1].ValueEnd
                    $newText = $text.Substring(0, $at) + "," + $newLine + '  "mcpServers": ' + $servers + $text.Substring($at)
                }
            }
            elseif ($text[$serversMember.ValueStart] -ne "{") {
                # mcpServers is there but isn't an object (e.g. null).
                $newText = $text.Substring(0, $serversMember.ValueStart) + $servers + $text.Substring($serversMember.ValueEnd)
            }
            else {
                $inner = Get-JsonObjectMembers -Text $text -Open $serversMember.ValueStart
                $current = @($inner.Members | Where-Object { $_.Name -ceq $Name }) | Select-Object -Last 1
                if ($current) {
                    $currentEntry = Get-DictionaryValue -Dictionary (ConvertFrom-JsonText ("{" + (ConvertTo-JsonText "e") + ":" + $text.Substring($current.ValueStart, $current.ValueEnd - $current.ValueStart) + "}")) -Key "e"
                    $same = $currentEntry -is [System.Collections.IDictionary] -and $currentEntry.Count -eq $Entry.Count
                    foreach ($key in $Entry.Keys) {
                        if (-not $same) { break }
                        $same = (Get-DictionaryValue -Dictionary $currentEntry -Key $key) -ceq $Entry[$key]
                    }
                    if ($same) {
                        return "unchanged"
                    }
                    $value = $member.Substring($member.IndexOf("{"))
                    $newText = $text.Substring(0, $current.ValueStart) + $value + $text.Substring($current.ValueEnd)
                    $result = "updated"
                }
                elseif ($inner.Members.Count -eq 0) {
                    $newText = $text.Substring(0, $serversMember.ValueStart) + $servers + $text.Substring($inner.Close + 1)
                }
                else {
                    $at = $inner.Members[-1].ValueEnd
                    $newText = $text.Substring(0, $at) + "," + $newLine + $member + $text.Substring($at)
                }
            }
        }

        # Check the new text before writing it: it must read as JSON, have the same top-level keys plus
        # mcpServers at most, and hold the entry.
        $parsed = ConvertFrom-JsonText $newText
        $entryFound = Get-DictionaryValue -Dictionary (Get-DictionaryValue -Dictionary $parsed -Key "mcpServers") -Key $Name
        if (-not $entryFound -or (Get-DictionaryValue -Dictionary $entryFound -Key "url") -cne $Entry["url"]) {
            throw "The changed $Path would not hold the $Name server; it was left as it is."
        }
        if ($text.Trim()) {
            $before = @((ConvertFrom-JsonText $text).Keys)
            $missing = @($before | Where-Object { -not (Test-DictionaryKey -Dictionary $parsed -Key $_) })
            if ($missing.Count -gt 0 -or $parsed.Count -gt $before.Count + 1) {
                throw "The changed $Path would lose or add other settings; it was left as it is."
            }
        }

        if ($exists -and $attempt -eq 1) {
            New-Item -ItemType Directory -Path $BackupFolder -Force | Out-Null
            Copy-Item -LiteralPath $Path -Destination (Join-Path $BackupFolder ("claude.json.backup-" + (Get-Date -Format "yyyy-MM-dd_HHmmss"))) -Force
            # The five latest copies are enough.
            Get-ChildItem -LiteralPath $BackupFolder -Filter "claude.json.backup-*" |
                Sort-Object Name -Descending | Select-Object -Skip 5 |
                ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force }
        }

        # Written next to it, then swapped in, so Claude Code never reads half a file. Claude Code writes this
        # file too (each session keeps its state there): when it changed since it was read here, start again.
        $temp = "$Path.mose-tmp"
        [System.IO.File]::WriteAllText($temp, $newText, (New-Object System.Text.UTF8Encoding $false))
        try {
            if (-not $exists) {
                [System.IO.File]::Move($temp, $Path)
                return $result
            }
            if ([System.IO.File]::ReadAllText($Path) -ceq $text) {
                [System.IO.File]::Replace($temp, $Path, [NullString]::Value)
                return $result
            }
        }
        catch {
            # E.g. the file is open in another program for a moment: try again.
            if ($attempt -ge 5) {
                throw
            }
        }
        finally {
            if (Test-Path -LiteralPath $temp) {
                Remove-Item -LiteralPath $temp -Force
            }
        }
        if ($attempt -ge 5) {
            throw "$Path kept changing while it was being updated; run .\Start.ps1 -Skills again."
        }
        Start-Sleep -Milliseconds 300
    }
}

# "Basic <user:password in base64>", the Authorization header of a WordPress application password.
function Get-BasicAuthorization {
    param([pscredential]$Credential)

    $pair = $Credential.UserName + ":" + $Credential.GetNetworkCredential().Password
    return "Basic " + [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($pair))
}

# One request to the report site's MCP server: its HTTP status, its text, the MCP session it opened, or the
# network error when the site didn't answer.
function Invoke-ReportSiteRequest {
    param(
        [string]$Authorization,
        [string]$Body,
        [string]$SessionId,
        [string]$Method = "Post"
    )

    $headers = @{ Authorization = $Authorization; Accept = "application/json, text/event-stream" }
    if ($SessionId) {
        $headers["Mcp-Session-Id"] = $SessionId
    }
    $request = @{ Uri = $ReportSiteUrl; Method = $Method; Headers = $headers; UseBasicParsing = $true; UserAgent = "MOSE-Install-Skills"; TimeoutSec = 30 }
    if ($Body) {
        $request["Body"] = [System.Text.Encoding]::UTF8.GetBytes($Body)
        $request["ContentType"] = "application/json"
    }

    try {
        $response = Invoke-WebRequest @request
        $session = $null
        foreach ($key in @($response.Headers.Keys)) {
            if ($key -eq "Mcp-Session-Id") {
                $session = @($response.Headers[$key])[0]
            }
        }
        return [pscustomobject]@{ Status = [int]$response.StatusCode; Text = [string]$response.Content; SessionId = $session; NetworkError = $null }
    }
    catch {
        $webResponse = $null
        if ($_.Exception.PSObject.Properties["Response"]) {
            $webResponse = $_.Exception.Response
        }
        if (-not $webResponse) {
            return [pscustomobject]@{ Status = $null; Text = ""; SessionId = $null; NetworkError = $_.Exception.Message }
        }
        # PowerShell 7 puts the answer's text in ErrorDetails; Windows PowerShell leaves it in the response.
        $text = ""
        if ($_.ErrorDetails -and $_.ErrorDetails.Message) {
            $text = $_.ErrorDetails.Message
        }
        elseif ($webResponse.PSObject.Methods["GetResponseStream"]) {
            try {
                $reader = New-Object System.IO.StreamReader($webResponse.GetResponseStream())
                $text = $reader.ReadToEnd()
                $reader.Dispose()
            }
            catch {
                $text = ""
            }
        }
        return [pscustomobject]@{ Status = [int]$webResponse.StatusCode; Text = [string]$text; SessionId = $null; NetworkError = $null }
    }
}

# The JSON of an MCP or WordPress answer, also when it comes as server-sent events ("data: {...}"), or $null.
function ConvertFrom-ReportSiteText {
    param([string]$Text)

    $json = $Text
    $data = @($Text -split "`r?`n" | Where-Object { $_ -like "data:*" })
    if ($data.Count -gt 0) {
        $json = $data[-1].Substring(5)
    }
    try {
        return ConvertFrom-JsonText $json
    }
    catch {
        return $null
    }
}

# Checks the sign-in on the report site as Claude Code will use it: starts an MCP session (initialize), lists
# one report with ardareport/list-reports, then ends the session. Returns what happened; Message says it in
# words, without the password.
function Test-ReportSiteLogin {
    param([pscredential]$Credential)

    $authorization = Get-BasicAuthorization -Credential $Credential
    $check = [pscustomobject]@{ Ok = $false; Status = $null; Message = ""; Rejected = $false; Server = ""; ReadsReports = $false; ReportsMessage = "" }

    $initialize = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"MOSE Install-Skills","version":"1.0"}}}'
    $answer = Invoke-ReportSiteRequest -Authorization $authorization -Body $initialize
    $check.Status = $answer.Status
    if ($null -eq $answer.Status) {
        $check.Message = "the site didn't answer: $($answer.NetworkError)"
        return $check
    }

    $json = ConvertFrom-ReportSiteText $answer.Text
    if ($answer.Status -ne 200) {
        $code = [string](Get-DictionaryValue -Dictionary $json -Key "code")
        $reason = [regex]::Replace([string](Get-DictionaryValue -Dictionary $json -Key "message"), '<[^>]+>', '').Trim()
        $check.Message = "HTTP $($answer.Status)$(if ($code) { " $code" })$(if ($reason) { ": $reason" })"
        if ($code -in "incorrect_password", "invalid_username", "invalid_email") {
            $check.Rejected = $true
            $check.Message += " Check the user name and the application password (WordPress: Users > Profile > Application Passwords)."
        }
        elseif ($answer.Status -eq 401) {
            # With a user and an application password, WordPress answers incorrect_password or invalid_username
            # when they are wrong. "Not logged in" means it never saw them.
            $check.Message += " WordPress didn't receive the sign-in. The site offers application passwords, so the web server most likely drops the Authorization header before WordPress sees it: a site with plain permalinks has no WordPress block in its .htaccess to pass it on. Add this line at the top of the site's .htaccess (hosting file manager or FTP), then run .\Start.ps1 -Skills again:"
            $check.Message += "`n      SetEnvIf Authorization `"(.*)`" HTTP_AUTHORIZATION=`$1"
        }
        elseif ($answer.Status -eq 403) {
            $check.Message += " The user signed in but may not use the MCP server: use an Administrator or Editor of the site."
        }
        elseif ($answer.Status -eq 404) {
            $check.Message += " No MCP server at this address: is the WordPress MCP Adapter plugin active on the site?"
        }
        return $check
    }

    $result = Get-DictionaryValue -Dictionary $json -Key "result"
    if (-not $result) {
        $check.Message = "HTTP 200, but the answer isn't an MCP initialize result."
        return $check
    }
    $check.Ok = $true
    $serverInfo = Get-DictionaryValue -Dictionary $result -Key "serverInfo"
    $check.Server = (@((Get-DictionaryValue -Dictionary $serverInfo -Key "name"), (Get-DictionaryValue -Dictionary $serverInfo -Key "version")) | Where-Object { $_ }) -join " "
    $check.Message = "HTTP 200"

    # Reading one report proves the user may read the private reports and that the site offers the plugin's
    # abilities to MCP clients.
    if ($answer.SessionId) {
        [void](Invoke-ReportSiteRequest -Authorization $authorization -SessionId $answer.SessionId -Body '{"jsonrpc":"2.0","method":"notifications/initialized"}')
        $call = '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"mcp-adapter-execute-ability","arguments":{"ability_name":"ardareport/list-reports","parameters":{"per_page":1}}}}'
        $list = Invoke-ReportSiteRequest -Authorization $authorization -SessionId $answer.SessionId -Body $call
        $listJson = ConvertFrom-ReportSiteText $list.Text
        $listResult = Get-DictionaryValue -Dictionary $listJson -Key "result"
        $listText = (@(Get-DictionaryValue -Dictionary $listResult -Key "content") | ForEach-Object { Get-DictionaryValue -Dictionary $_ -Key "text" }) -join " "
        if ($list.Status -eq 200 -and $listResult -and -not (Get-DictionaryValue -Dictionary $listResult -Key "isError")) {
            $check.ReadsReports = $true
            $check.ReportsMessage = "it reads the reports (ardareport/list-reports answered)"
        }
        else {
            $errorText = [string](Get-DictionaryValue -Dictionary (Get-DictionaryValue -Dictionary $listJson -Key "error") -Key "message")
            $detail = (@($errorText, $listText) | Where-Object { $_ }) -join " "
            if ($detail.Length -gt 300) { $detail = $detail.Substring(0, 300) + "..." }
            $check.ReportsMessage = "ardareport/list-reports didn't answer (HTTP $($list.Status)$(if ($detail) { ": $detail" })). The user must be an Administrator or Editor, and the site needs WordPress 6.9 or later with the mose-wordpress plugin's abilities.php."
        }
        [void](Invoke-ReportSiteRequest -Authorization $authorization -SessionId $answer.SessionId -Method "Delete")
    }
    return $check
}

# Asks for the WordPress user and application password; $null when nothing is typed.
function Read-ReportSiteLogin {
    param([string]$DefaultUser)

    $prompt = "  WordPress user name"
    if ($DefaultUser) {
        $prompt += " [$DefaultUser]"
    }
    $user = ([string](Read-Host -Prompt $prompt)).Trim()
    if (-not $user) {
        $user = $DefaultUser
    }
    if (-not $user) {
        return $null
    }
    $secret = Read-Host -Prompt "  Application password of $user (typed text stays hidden)" -AsSecureString
    if ($secret.Length -eq 0) {
        return $null
    }
    return New-Object System.Management.Automation.PSCredential -ArgumentList $user, $secret
}

# Runs the helper the way Claude Code does (in cmd.exe) and checks that it gives the Authorization header of
# $Credential. Returns $null when it does, or what went wrong; never what it printed.
function Test-ReportSiteHelper {
    param([pscredential]$Credential)

    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = if ($env:ComSpec) { $env:ComSpec } else { "cmd.exe" }
    $info.Arguments = '/d /s /c "' + $ReportSiteHelperCommand + '"'
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.CreateNoWindow = $true
    $process = [System.Diagnostics.Process]::Start($info)
    $errors = $process.StandardError.ReadToEndAsync()
    $output = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()

    if ($process.ExitCode -ne 0) {
        return "it stopped with exit code $($process.ExitCode): $($errors.Result.Trim())"
    }
    $headers = $null
    try {
        $headers = ConvertFrom-JsonText $output.Trim()
    }
    catch {
        return "its output isn't JSON."
    }
    if ((Get-DictionaryValue -Dictionary $headers -Key "Authorization") -cne (Get-BasicAuthorization -Credential $Credential)) {
        return "it doesn't give the Authorization header of the stored sign-in."
    }
    return $null
}

# The whole setup: the sign-in (kept, or asked and checked), the helper, the server in Claude Code's config.
function Connect-ReportSite {
    Write-Host ""
    Write-Host "Report site for Claude: $ReportSiteUrl" -ForegroundColor Cyan

    # A console is needed to ask for the password; without one, only a stored sign-in can be used.
    $canAsk = [Environment]::UserInteractive -and -not ([Environment]::GetCommandLineArgs() | Where-Object { $_ -like "-NonI*" })

    $stored = $null
    if (Test-Path -LiteralPath $ReportSiteLoginPath -PathType Leaf) {
        try {
            $stored = Import-Clixml -LiteralPath $ReportSiteLoginPath
        }
        catch {
            Write-Warning "The stored WordPress sign-in ($ReportSiteLoginPath) can't be read by this Windows user on this computer: $($_.Exception.Message)"
        }
    }

    $credential = $null
    if ($stored) {
        $keep = "y"
        if ($canAsk) {
            $keep = Read-Host -Prompt "  A WordPress sign-in is stored for $($stored.UserName). Keep it? [Y/n]"
        }
        if ($keep -notmatch '^\s*n') {
            $credential = $stored
        }
    }
    elseif (-not $canAsk) {
        Write-Warning "No WordPress sign-in is stored, and it can only be asked in a console: run .\Start.ps1 -Skills in PowerShell."
        return
    }
    else {
        Write-Host "  Claude reads the private reports as a WordPress user who may read them (Administrator or Editor), with an application password."
        Write-Host "  Create one in WordPress (Users > Profile > Application Passwords, named e.g. Claude $env:COMPUTERNAME) and paste it here."
    }

    # A sign-in WordPress refuses is asked again, three times at most; one it never received (the web server
    # problem above) is kept, since it may well be right.
    $fallback = $stored
    for ($attempt = 1; ; $attempt++) {
        if (-not $credential) {
            $credential = Read-ReportSiteLogin -DefaultUser $(if ($stored) { $stored.UserName } else { "" })
            if (-not $credential) {
                if (-not $fallback) {
                    Write-Warning "No sign-in given, so Claude can't read the reports yet. Run .\Start.ps1 -Skills again to add it."
                    return
                }
                Write-Host "  Nothing typed: the stored sign-in is kept."
                $credential = $fallback
            }
        }

        Write-Host "  Checking the sign-in of $($credential.UserName)..." -ForegroundColor DarkGray
        $check = Test-ReportSiteLogin -Credential $credential
        if (-not $check.Rejected) {
            break
        }
        Write-Warning "WordPress refused the sign-in of $($credential.UserName): $($check.Message)"
        if ([object]::ReferenceEquals($credential, $fallback)) {
            $fallback = $null
        }
        $credential = $null
        if (-not $canAsk -or $attempt -ge 3) {
            Write-Warning "Nothing was changed. Run .\Start.ps1 -Skills again with the right sign-in."
            return
        }
    }

    New-Item -ItemType Directory -Path $ReportSiteFolder -Force | Out-Null
    if (-not [object]::ReferenceEquals($credential, $stored)) {
        $credential | Export-Clixml -LiteralPath $ReportSiteLoginPath -Force
        Write-Host "  Saved the sign-in of $($credential.UserName), encrypted for this Windows user, to $ReportSiteLoginPath" -ForegroundColor Green
    }
    [System.IO.File]::WriteAllText($ReportSiteHelperPath, $ReportSiteHelper, (New-Object System.Text.UTF8Encoding $false))

    $entry = [ordered]@{ type = "http"; url = $ReportSiteUrl; headersHelper = $ReportSiteHelperCommand }
    $change = Set-ClaudeMcpServer -Path $ClaudeConfigPath -Name $ReportSiteName -Entry $entry -BackupFolder $ReportSiteFolder
    $changeText = @{ added = "added to"; updated = "updated in"; unchanged = "already in" }[$change]
    Write-Host "  MCP server $ReportSiteName $changeText $ClaudeConfigPath (user scope: every Claude Code session of this Windows user)." -ForegroundColor Green

    $helperProblem = Test-ReportSiteHelper -Credential $credential
    if ($helperProblem) {
        Write-Warning "The header helper Claude Code runs ($ReportSiteHelperPath) doesn't work: $helperProblem"
    }

    # Claude Code may have written the file again from an older copy in the meantime.
    $config = ConvertFrom-JsonText ([System.IO.File]::ReadAllText($ClaudeConfigPath))
    if (-not (Get-DictionaryValue -Dictionary (Get-DictionaryValue -Dictionary $config -Key "mcpServers") -Key $ReportSiteName)) {
        Write-Warning "$ReportSiteName is no longer in ${ClaudeConfigPath}: Claude Code wrote the file again meanwhile. Run .\Start.ps1 -Skills again."
    }

    if ($check.Ok) {
        Write-Host "  Sign-in checked: $($check.Message), MCP server $($check.Server)$(if ($check.ReadsReports) { "; $($check.ReportsMessage)" })." -ForegroundColor Green
        if (-not $check.ReadsReports -and $check.ReportsMessage) {
            Write-Warning $check.ReportsMessage
        }
        Write-Host "  Start a new Claude session to use it: Claude lists $ReportSiteName among its MCP servers and reads a report from its link." -ForegroundColor DarkGray
    }
    else {
        Write-Warning "Sign-in check failed: $($check.Message)"
        Write-Host "  The sign-in is saved and the server registered anyway; Claude reads the reports once the check passes." -ForegroundColor DarkGray
    }
}

if ($ReportSite) {
    Connect-ReportSite
}

# Opened last, so the browser doesn't take the focus while the console asks for the sign-in above.
if ($OpenUpload -and $packages.Count -gt 0) {
    Start-Process -FilePath "explorer.exe" -ArgumentList "/select,`"$($packages[0])`""
    Start-Process -FilePath $UploadPage
}
