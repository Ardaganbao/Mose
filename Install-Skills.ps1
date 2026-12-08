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
    [switch]$OpenUpload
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
    if ($OpenUpload) {
        Start-Process -FilePath "explorer.exe" -ArgumentList "/select,`"$($packages[0])`""
        Start-Process -FilePath $UploadPage
    }
}
