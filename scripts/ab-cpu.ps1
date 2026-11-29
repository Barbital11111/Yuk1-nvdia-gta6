# A/B three runtime switch sets for the CPU side of a frame, one run each.
# Usage: powershell -ExecutionPolicy Bypass -File scripts\ab-cpu.ps1
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
Set-ExecutionPolicy -Scope Process Bypass -Force -ErrorAction SilentlyContinue
$game = 'D:\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
$out = Join-Path $root 'runs\ab-cpu.txt'
"" | Set-Content $out -Encoding UTF8

$runs = @(
    @{ Tag = 'cpu-a-base'; Extra = '' },
    @{ Tag = 'cpu-b-join'; Extra = 'VICTORY_JOIN_COPIES=1;VICTORY_LAND_SKIP=1' },
    @{ Tag = 'cpu-c-steps'; Extra = 'VICTORY_CARD_STEPS=1;VICTORY_CARD_REHASH_RUNS=0' }
)

foreach ($r in $runs) {
    for ($i = 0; $i -lt 20; $i++) {
        $p = Get-Process victory -ErrorAction SilentlyContinue
        if (-not $p) { break }
        $p | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
    $args = @{
        Game = $game
        Console = 'series-s'
        ExeDir = 'target-bvh\release'
        LandThreads = 8
        Tag = $r.Tag
        Seconds = 150
        Haze = $true
        Ambient = 0.35
        AmbientAir = 0
    }
    if ($r.Extra) { $args.Extra = $r.Extra }
    "=== $($r.Tag) extra=$($r.Extra)" | Add-Content $out -Encoding UTF8
    try {
        & (Join-Path $root 'scripts\play-3070.ps1') @args 2>&1 | Out-Null
    } catch {
        "launch failed: $_" | Add-Content $out -Encoding UTF8
    }
    Start-Sleep -Seconds 5
    $log = Get-ChildItem (Join-Path $root "runs\3070-$($r.Tag)-*.log") -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime | Select-Object -Last 1
    if (-not $log) {
        'no log' | Add-Content $out -Encoding UTF8
        continue
    }
    "log: $($log.Name) $([math]::Round($log.Length/1MB,1)) MB" | Add-Content $out -Encoding UTF8
    $lines = Get-Content $log.FullName -Tail 4000
    $frames = $lines | Select-String -Pattern 'INFO victory_gpu::host: [0-9.]+ fps, [0-9.]+ ms/frame'
    foreach ($f in ($frames | Select-Object -Last 3)) {
        ($f.Line -replace '.*INFO victory_gpu::host: ', '') | Add-Content $out -Encoding UTF8
    }
    foreach ($pat in @('texture refreshes per frame, all threads', 'host copies in the card.s memory:', 'merging what was fetched', 'title memory by address')) {
        $hit = $lines | Select-String -Pattern $pat | Select-Object -Last 1
        if ($hit) { ($hit.Line -replace '.*INFO victory_gpu::[a-z:]+: ', '') | Add-Content $out -Encoding UTF8 }
    }
    '' | Add-Content $out -Encoding UTF8
}
'done' | Add-Content $out -Encoding UTF8
