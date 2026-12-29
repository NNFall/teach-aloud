[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression

$repoRoot = Split-Path -Parent $PSScriptRoot
$distDir = Join-Path $repoRoot 'dist'
$archivePath = Join-Path $distDir 'TeachAloud-Windows-portable.zip'
$githubRoot = 'https://github.com/NNFall/teach-aloud/blob/main/'

function Resolve-LocalMarkdownTarget {
    param(
        [Parameter(Mandatory = $true)][string] $DocumentPath,
        [Parameter(Mandatory = $true)][string] $Destination
    )

    $target = $Destination.Trim()
    if ($target.StartsWith('<') -and $target.EndsWith('>')) {
        $target = $target.Substring(1, $target.Length - 2)
    }
    if ($target -match '^(?:[A-Za-z][A-Za-z0-9+.-]*:|//|#)') {
        return $null
    }

    $targetMatch = [System.Text.RegularExpressions.Regex]::Match(
        $target,
        '^(?<path>[^?#]*)(?<suffix>[?#].*)?$'
    )
    if (-not $targetMatch.Success -or [string]::IsNullOrEmpty($targetMatch.Groups['path'].Value)) {
        return $null
    }

    $targetPath = [System.Uri]::UnescapeDataString($targetMatch.Groups['path'].Value).Replace('\', '/')
    $isRooted = $targetPath.StartsWith('/')
    $targetPath = $targetPath.TrimStart('/')
    $segments = [System.Collections.Generic.List[string]]::new()
    if (-not $isRooted) {
        $documentDirectory = [System.IO.Path]::GetDirectoryName($DocumentPath)
        if (-not [string]::IsNullOrEmpty($documentDirectory)) {
            $documentDirectory = $documentDirectory.Replace('\', '/')
            foreach ($segment in $documentDirectory.Split('/')) {
                if (-not [string]::IsNullOrEmpty($segment) -and $segment -ne '.') {
                    $segments.Add($segment)
                }
            }
        }
    }

    $outsideProject = $false
    foreach ($segment in $targetPath.Split('/')) {
        if ([string]::IsNullOrEmpty($segment) -or $segment -eq '.') {
            continue
        }
        if ($segment -eq '..') {
            if ($segments.Count -eq 0) {
                $outsideProject = $true
            }
            else {
                $segments.RemoveAt($segments.Count - 1)
            }
        }
        else {
            $segments.Add($segment)
        }
    }

    [pscustomobject]@{
        Path = [string]::Join('/', [string[]]$segments.ToArray())
        Suffix = $targetMatch.Groups['suffix'].Value
        OutsideProject = $outsideProject
    }
}

function Rewrite-ArchiveMarkdownLinks {
    param(
        [Parameter(Mandatory = $true)][string] $DocumentPath,
        [Parameter(Mandatory = $true)][string] $Text,
        [Parameter(Mandatory = $true)][System.Collections.Generic.HashSet[string]] $ArchiveTargets,
        [Parameter(Mandatory = $true)][string] $GitHubRoot
    )

    $pattern = '(?<prefix>!?\[[^\]]*\]\()(?<destination><[^>]+>|[^)\s]+)(?<title>\s+[^)]*)?(?<close>\))'
    $evaluator = [System.Text.RegularExpressions.MatchEvaluator] {
        param($match)

        $resolved = Resolve-LocalMarkdownTarget -DocumentPath $DocumentPath -Destination $match.Groups['destination'].Value
        if ($null -eq $resolved) {
            return $match.Value
        }
        if ($resolved.OutsideProject) {
            throw "Markdown target escapes the project root in ${DocumentPath}: $($match.Groups['destination'].Value)"
        }
        if ($ArchiveTargets.Contains($resolved.Path)) {
            return $match.Value
        }

        $escapedSegments = foreach ($segment in $resolved.Path.Split('/')) {
            [System.Uri]::EscapeDataString($segment)
        }
        $remoteTarget = $GitHubRoot + [string]::Join('/', [string[]]$escapedSegments) + $resolved.Suffix
        return $match.Groups['prefix'].Value + $remoteTarget + $match.Groups['title'].Value + $match.Groups['close'].Value
    }
    [System.Text.RegularExpressions.Regex]::Replace($Text, $pattern, $evaluator)
}

function Assert-NoBrokenArchiveMarkdownLinks {
    param(
        [Parameter(Mandatory = $true)][string] $DocumentPath,
        [Parameter(Mandatory = $true)][string] $Text,
        [Parameter(Mandatory = $true)][System.Collections.Generic.HashSet[string]] $ArchiveTargets
    )

    $pattern = '(?<prefix>!?\[[^\]]*\]\()(?<destination><[^>]+>|[^)\s]+)(?<title>\s+[^)]*)?(?<close>\))'
    foreach ($match in [System.Text.RegularExpressions.Regex]::Matches($Text, $pattern)) {
        $resolved = Resolve-LocalMarkdownTarget -DocumentPath $DocumentPath -Destination $match.Groups['destination'].Value
        if ($null -eq $resolved) {
            continue
        }
        if ($resolved.OutsideProject) {
            throw "Markdown target escapes the project root in ${DocumentPath}: $($match.Groups['destination'].Value)"
        }
        if (-not $ArchiveTargets.Contains($resolved.Path)) {
            throw "Broken relative Markdown link remains in ${DocumentPath}: $($match.Groups['destination'].Value)"
        }
    }
}

$requiredSources = @(
    'build/TeachAloud.exe'
    'README.md'
    'docs/ru.md'
    'tools/present.py'
    'tools/PRESENTATION.md'
    'tools/presentation-requirements.txt'
    'third_party/godot/LICENSE.txt'
    'third_party/godot/COPYRIGHT.txt'
)
$packageSources = [System.Collections.Generic.List[string]]::new()
$packageSources.AddRange([string[]]$requiredSources)
# Include all illustrations referenced by the two guides for offline reading.
foreach ($imageName in @('classroom','course-map','entrance','pupil','robot-lab','rover','slide-pointer')) {
    $packageSources.Add("docs/images/$imageName.png")
}
$startSourcePath = Join-Path $repoRoot 'docs/START-RU.txt'
if (-not (Test-Path -LiteralPath $startSourcePath -PathType Leaf)) {
    throw 'Required package note is missing: docs/START-RU.txt'
}

foreach ($relativePath in $packageSources) {
    $sourcePath = Join-Path $repoRoot $relativePath
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        throw "Required package file is missing: $relativePath"
    }
    $item = Get-Item -LiteralPath $sourcePath
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to package a reparse point: $relativePath"
    }
}

$exePath = Join-Path $repoRoot 'build/TeachAloud.exe'
$exeStream = [System.IO.File]::OpenRead($exePath)
$exeReader = [System.IO.BinaryReader]::new($exeStream)
try {
    if ($exeStream.Length -lt 256) {
        throw 'The Windows executable is too small to be a valid build.'
    }
    $exeStream.Position = 0x3c
    $peOffset = $exeReader.ReadInt32()
    if ($peOffset -lt 0 -or ($peOffset + 92) -gt $exeStream.Length) {
        throw 'The Windows executable has an invalid PE header offset.'
    }
    $exeStream.Position = $peOffset
    if ($exeReader.ReadUInt32() -ne 0x00004550) {
        throw 'The Windows executable has an invalid PE signature.'
    }
    $machine = $exeReader.ReadUInt16()
    $exeStream.Position = $peOffset + 4 + 20 + 68
    $subsystem = $exeReader.ReadUInt16()
}
finally {
    $exeReader.Dispose()
    $exeStream.Dispose()
}
if ($machine -ne 0x8664 -or $subsystem -ne 2) {
    throw ('Expected a Windows x86_64 GUI executable; got PE machine 0x{0:X4}, subsystem {1}.' -f $machine, $subsystem)
}

$entryNames = [System.Collections.Generic.List[string]]::new()
$archiveTargets = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($relativePath in $packageSources) {
    $entryNames.Add("TeachAloud/$($relativePath.Replace('\', '/'))")
    $null = $archiveTargets.Add($relativePath.Replace('\', '/'))
}
$entryNames.Add('TeachAloud/START_RU.txt')
$null = $archiveTargets.Add('START_RU.txt')
$expectedNames = @($entryNames | Sort-Object)

$archivedMarkdown = @{}
foreach ($relativePath in @('README.md', 'docs/ru.md', 'tools/PRESENTATION.md')) {
    $markdownPath = Join-Path $repoRoot $relativePath
    $markdownText = [System.IO.File]::ReadAllText($markdownPath, [System.Text.Encoding]::UTF8)
    $markdownText = Rewrite-ArchiveMarkdownLinks -DocumentPath $relativePath -Text $markdownText -ArchiveTargets $archiveTargets -GitHubRoot $githubRoot
    Assert-NoBrokenArchiveMarkdownLinks -DocumentPath $relativePath -Text $markdownText -ArchiveTargets $archiveTargets
    $archivedMarkdown[$relativePath] = $markdownText
}

New-Item -ItemType Directory -Path $distDir -Force | Out-Null
$fileStream = [System.IO.File]::Open($archivePath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
$archive = [System.IO.Compression.ZipArchive]::new($fileStream, [System.IO.Compression.ZipArchiveMode]::Create, $false)
try {
    foreach ($relativePath in $packageSources) {
        $entryName = "TeachAloud/$($relativePath.Replace('\', '/'))"
        $entry = $archive.CreateEntry($entryName, [System.IO.Compression.CompressionLevel]::Optimal)
        $entryStream = $entry.Open()
        try {
            if ($archivedMarkdown.ContainsKey($relativePath)) {
                $writer = [System.IO.StreamWriter]::new($entryStream, [System.Text.UTF8Encoding]::new($false))
                try { $writer.Write($archivedMarkdown[$relativePath]) } finally { $writer.Dispose() }
            }
            else {
                $inputStream = [System.IO.File]::OpenRead((Join-Path $repoRoot $relativePath))
                try { $inputStream.CopyTo($entryStream) } finally { $inputStream.Dispose() }
            }
        }
        finally {
            $entryStream.Dispose()
        }
    }

    $startEntry = $archive.CreateEntry('TeachAloud/START_RU.txt', [System.IO.Compression.CompressionLevel]::Optimal)
    $startStream = $startEntry.Open()
    try {
        $startInput = [System.IO.File]::OpenRead($startSourcePath)
        try { $startInput.CopyTo($startStream) } finally { $startInput.Dispose() }
    }
    finally {
        $startStream.Dispose()
    }
}
finally {
    $archive.Dispose()
    $fileStream.Dispose()
}

$verifyStream = [System.IO.File]::OpenRead($archivePath)
$verifyArchive = [System.IO.Compression.ZipArchive]::new($verifyStream, [System.IO.Compression.ZipArchiveMode]::Read, $false)
try {
    $actualNames = @($verifyArchive.Entries | ForEach-Object { $_.FullName } | Sort-Object)
    if ($actualNames.Count -ne $expectedNames.Count) {
        throw "Archive entry count mismatch: expected $($expectedNames.Count), found $($actualNames.Count)."
    }
    for ($index = 0; $index -lt $expectedNames.Count; $index++) {
        if ($actualNames[$index] -cne $expectedNames[$index]) {
            throw "Unexpected archive entry: expected '$($expectedNames[$index])', found '$($actualNames[$index])'."
        }
    }
    foreach ($entryName in $actualNames) {
        if ($entryName -match '(^|/)(ai|models|connection\.json|\.git|\.godot)(/|$)|(^|/)tools/godot(/|$)') {
            throw "Forbidden archive entry found: $entryName"
        }
    }
    $exeEntry = $verifyArchive.GetEntry('TeachAloud/build/TeachAloud.exe')
    $zipHash = [System.Security.Cryptography.SHA256]::Create()
    $entryStream = $exeEntry.Open()
    try {
        $packagedExeHash = ([System.BitConverter]::ToString($zipHash.ComputeHash($entryStream))).Replace('-', '')
    }
    finally {
        $entryStream.Dispose()
        $zipHash.Dispose()
    }
}
finally {
    $verifyArchive.Dispose()
    $verifyStream.Dispose()
}
$sourceExeHash = (Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash
if ($packagedExeHash -ne $sourceExeHash) {
    throw 'The executable bytes in the ZIP do not match build/TeachAloud.exe.'
}

$archiveInfo = Get-Item -LiteralPath $archivePath
Write-Host "Portable package created: $archivePath"
Write-Host ('ZIP size: {0:N0} bytes; entries: {1}; executable SHA-256 verified.' -f $archiveInfo.Length, $expectedNames.Count)
Write-Host 'No backend folder, model files, connection config, or Godot editor/template binaries were packaged.'
