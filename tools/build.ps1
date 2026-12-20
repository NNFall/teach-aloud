[CmdletBinding()]
param(
    [string] $GodotConsoleExe = (Join-Path $PSScriptRoot 'godot\Godot_console.exe')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$projectDir = Join-Path $repoRoot 'game'
$presetPath = Join-Path $projectDir 'export_presets.cfg'
$outputDir = Join-Path $repoRoot 'build'
$outputExe = Join-Path $outputDir 'TeachAloud.exe'

if (-not (Test-Path -LiteralPath $GodotConsoleExe -PathType Leaf)) {
    throw "Godot console executable was not found: $GodotConsoleExe"
}
$GodotConsoleExe = (Resolve-Path -LiteralPath $GodotConsoleExe).Path

foreach ($requiredFile in @(
    (Join-Path $projectDir 'project.godot'),
    (Join-Path $projectDir 'scripts\main.gd'),
    (Join-Path $projectDir 'scripts\offline.gd'),
    $presetPath,
    (Join-Path $projectDir 'assets\branding\teach-aloud.svg')
)) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Required project file is missing: $requiredFile"
    }
}

$versionLines = & $GodotConsoleExe --headless --version
if ($LASTEXITCODE -ne 0) {
    throw "Could not read Godot version (exit $LASTEXITCODE)."
}
$godotVersion = ($versionLines | Select-Object -First 1).ToString().Trim()
if ($godotVersion -notmatch '^(?<templateVersion>\d+\.\d+\.stable)(?:\.|$)') {
    throw "Expected a stable Godot 4.x release; found '$godotVersion'."
}
$templateVersion = $Matches.templateVersion

$godotInstallDir = Split-Path -Parent $GodotConsoleExe
$templateCandidates = @(
    (Join-Path $godotInstallDir "editor_data\export_templates\$templateVersion"),
    (Join-Path ([Environment]::GetFolderPath('ApplicationData')) "Godot\export_templates\$templateVersion")
)
$templatePath = $null
foreach ($candidate in $templateCandidates) {
    $candidateTemplate = Join-Path $candidate 'windows_release_x86_64.exe'
    if (Test-Path -LiteralPath $candidateTemplate -PathType Leaf) {
        $templatePath = $candidateTemplate
        break
    }
}
if (-not $templatePath) {
    throw "Godot $templateVersion Windows x86_64 release template was not found. Checked: $($templateCandidates -join '; ')"
}

New-Item -ItemType Directory -Path $outputDir -Force | Out-Null

Write-Host "Godot: $godotVersion"
Write-Host "Windows release template: $templatePath"
Write-Host 'Importing project resources...'
& $GodotConsoleExe --headless --path $projectDir --editor --import
if ($LASTEXITCODE -ne 0) {
    throw "Godot resource import failed (exit $LASTEXITCODE)."
}

Write-Host "Exporting Windows x86_64 release to $outputExe ..."
& $GodotConsoleExe --headless --path $projectDir --export-release 'Windows Desktop' $outputExe
if ($LASTEXITCODE -ne 0) {
    throw "Windows export failed (exit $LASTEXITCODE)."
}
if (-not (Test-Path -LiteralPath $outputExe -PathType Leaf)) {
    throw "Export command succeeded but the executable is missing: $outputExe"
}

function Get-PeInfo {
    param([Parameter(Mandatory = $true)][string] $Path)

    $stream = [System.IO.File]::OpenRead($Path)
    $reader = [System.IO.BinaryReader]::new($stream)
    try {
        if ($stream.Length -lt 256) {
            throw "File is too small to be a Windows executable: $Path"
        }
        $stream.Position = 0x3c
        $peOffset = $reader.ReadInt32()
        if ($peOffset -lt 0 -or ($peOffset + 92) -gt $stream.Length) {
            throw "Invalid PE header offset in $Path"
        }
        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550) {
            throw "Invalid PE signature in $Path"
        }
        $machine = $reader.ReadUInt16()
        $stream.Position = $peOffset + 4 + 20 + 68
        $subsystem = $reader.ReadUInt16()
        [pscustomobject]@{
            Machine = $machine
            Subsystem = $subsystem
        }
    }
    finally {
        $reader.Dispose()
        $stream.Dispose()
    }
}

$peInfo = Get-PeInfo -Path $outputExe
if ($peInfo.Machine -ne 0x8664) {
    throw ('Exported executable is not x86_64 (PE machine 0x{0:X4}).' -f $peInfo.Machine)
}
if ($peInfo.Subsystem -ne 2) {
    throw "Exported executable uses PE subsystem $($peInfo.Subsystem); expected Windows GUI (2)."
}

$sidecarPck = Join-Path $outputDir 'TeachAloud.pck'
if (Test-Path -LiteralPath $sidecarPck) {
    throw "An unexpected sidecar PCK exists although this preset embeds project data: $sidecarPck"
}

Write-Host 'Running headless smoke test with --no-service...'
$smokeProcess = Start-Process -FilePath $outputExe `
    -ArgumentList @('--headless', '--quit-after', '120', '--', '--no-service') `
    -WindowStyle Hidden -PassThru -Wait
if ($smokeProcess.ExitCode -ne 0) {
    throw "Exported game smoke test failed (exit $($smokeProcess.ExitCode))."
}

$result = Get-Item -LiteralPath $outputExe
Write-Host ('Export complete: {0} ({1:N0} bytes, Windows x86_64 GUI, embedded PCK)' -f $result.FullName, $result.Length)
