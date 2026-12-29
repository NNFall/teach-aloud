[CmdletBinding()]
param(
    [string] $GodotConsoleExe = (Join-Path $PSScriptRoot 'godot\Godot_console.exe'),
    [string[]] $Suite = @(),
    [switch] $SkipPython
)

# A private temporary profile keeps settings, D24 words and voice endpoints
# out of the test process. Voice fixtures use loopback and generated PCM.
$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$godot = (Resolve-Path -LiteralPath $GodotConsoleExe).Path
$suites = @(Get-ChildItem -LiteralPath (Join-Path $repository 'tests') -File -Filter '*.gd' | Sort-Object Name)
if ($Suite.Count) {
    $missing = @($Suite | Where-Object { $_ -notin $suites.BaseName })
    if ($missing.Count) { throw "Unknown suite(s): $missing" }
    $suites = @($suites | Where-Object { $_.BaseName -in $Suite })
}
if (-not $suites.Count) { throw 'No Godot tests found.' }
$fixed = @('course_play','navigation','acting','gestures','lesson','gait','guide',
    'highlight','teacher_hands','teacher_seat','pupil_jobs','robot_demo','presentation','mini_lesson','window_practice','quick_help',
    'relay_lesson','handoff','bench_parts','robot_assembly','pupil_acting','workstations','scene_picker','hud_clarity','line_card_bench')
$run = Join-Path $repository ('build\checks\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Path $run | Out-Null
Write-Output "Logs: $run"
$environment = @{}
$failed = @()
Push-Location $repository
try {
    foreach ($key in @('APPDATA','LOCALAPPDATA','OPENAI_API_KEY','TEACH_ALOUD_SERVER_URL','TEACH_ALOUD_SESSION_TOKEN')) {
        $environment[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, $null, 'Process')
    }
    $env:APPDATA = $run
    $env:LOCALAPPDATA = $run
    # Native stderr is captured below. Inspect exit status and completion
    # markers as a timed-out SceneTree can otherwise appear to have passed.
    $ErrorActionPreference = 'Continue'
    $importLog = Join-Path $run 'import.log'
    & $godot --headless --path game --import *> $importLog
    if ($LASTEXITCODE -or (Select-String -LiteralPath $importLog -Pattern 'ERROR:' -Quiet)) {
        throw 'Godot import failed. See import.log.'
    }
    foreach ($test in $suites) {
        $name = $test.BaseName
        $log = Join-Path $run "$name.log"
        $profile = Join-Path $run $name
        New-Item -ItemType Directory -Path $profile -ErrorAction Stop | Out-Null
        $env:APPDATA = $profile
        $env:LOCALAPPDATA = $profile
        $options = @('--headless','--audio-driver','Dummy','--path','game','--quit-after','30000')
        if ($name -in $fixed) { $options += @('--fixed-fps','60') }
        $options += @('--script', $test.FullName, '--','--no-service')
        & $godot @options *> $log
        $code = $LASTEXITCODE
        $output = Get-Content -LiteralPath $log -Raw -ErrorAction Stop
        $done = '(?m)^(?:QA_RESULT failures=0|(?:SLIDE_POINTER|WINDOW_STATION) checks=\d+ failures=0|RESULT failures=0|TOTAL \d+ FAIL 0|Course map checks passed|PASS: default \+ moved|.*\d+ checks, 0 failed)'
        if ($name -eq 'gait') { $done = 'steps, \d+ repeated foot' }
        # The native client logs ERROR when it correctly rejects our invalid
        # certificate or redirect fixture. Keep the line in the original log.
        $unexpected = $output
        if ($name -eq 'live_voice' -and $output -match 'PASS native WebSocket upgrade refuses redirects') {
            $unexpected = $output -replace "(?m)^ERROR: Invalid status code\. Got: '302', expected '101'\.\r?$", ''
            $unexpected = $unexpected -replace '(?m)^ERROR: Invalid response headers\.\r?$', ''
        }
        if ($name -eq 'voice' -and $output -match 'PASS streaming does not transmit the token or retry an untrusted certificate') {
            $unexpected = $output -replace '(?m)^ERROR: TLS handshake error: -9984\r?$', ''
        }
        if ($code -or $output -notmatch $done -or $unexpected -match '(?m)SCRIPT ERROR:|^ERROR:|^FAIL ') {
            $failed += $name
            Write-Output "FAIL $name (exit $code)"
        } else {
            Write-Output "PASS $name"
        }
    }
    if (-not $SkipPython) {
        $unittestLog = Join-Path $run 'python.log'
        $python = Get-Command py -ErrorAction SilentlyContinue
        $pythonFlags = @('-B', '-m', 'unittest', 'discover', '-s', 'qa/ai')
        if ($python) { & py -3 @pythonFlags *> $unittestLog } else { & python @pythonFlags *> $unittestLog }
        if ($LASTEXITCODE -or -not (Select-String -LiteralPath $unittestLog -Pattern '^OK' -Quiet)) {
            $failed += 'Python'
        } else {
            Select-String -LiteralPath $unittestLog -Pattern '^Ran ' | ForEach-Object { Write-Output $_.Line }
        }
    }
    if ($failed.Count) { throw "Failed suites: $($failed -join ', '). Logs: $run" }
    Write-Output "Godot suites passed: $($suites.Count)"
} finally {
    foreach ($key in $environment.Keys) {
        [Environment]::SetEnvironmentVariable($key, $environment[$key], 'Process')
    }
    Pop-Location
}
