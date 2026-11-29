param(
    [Parameter(Mandatory)][string]$Game,
    [ValidateSet('series-s', 'series-x')][string]$Console = 'series-s',
    [ValidateRange(0, 3)][int]$MipDrop = 1,
    # How much of the card's memory textures may use (50-97). Higher = less
    # texture paging at the cost of room for everything else.
    [ValidateRange(50, 97)][int]$Textures = 94,
    [int]$CardBuffersMB = 1024,
    [int]$CardWindowsMB = 512,
    [int]$Relay = 2,
    [int]$LandThreads = 8,
    [switch]$LandSkip,
    [int]$InPlace = 0,
    [switch]$PairsFirst,
    [switch]$NoDeepSkips,
    [switch]$NoWaterFix,
    [switch]$WaterExact,
    [switch]$WaterLight,
    [int]$ShaderOpt = -1,
    [switch]$WcBar,
    [switch]$Hooks,
    [switch]$NoGpuOnly,
    [switch]$ProbeRays,
    [switch]$RayTracing,
    [switch]$Bvh,
    [switch]$Haze,
    [switch]$NoHaze,
    [double]$Ambient = 0.8,
    [double]$AmbientAir = 1.5,
    [switch]$Prewarm,
    [switch]$DLSS,
    [ValidateSet('', 'dlaa', 'quality', 'balanced', 'performance', 'ultraperformance')][string]$DLSSMode = '',
    [ValidateSet('', 'default', 'j', 'k', 'l', 'm')][string]$DLSSTune = '',
    [switch]$FrameGen,
    [string]$StreamlineDir = '',
    [string]$Tag = '',
    [string]$Extra = '',
    [int]$Seconds = 0,
    [string]$ExeDir = 'target\release'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root (Join-Path $ExeDir 'victory.exe')
if (-not (Test-Path -LiteralPath $exe)) {
    $exe = Join-Path $root 'victory.exe'
}
if (-not (Test-Path -LiteralPath $exe)) {
    throw "Release binary not found next to script or in target\release\victory.exe"
}
if (-not (Test-Path -LiteralPath $Game)) {
    throw "Game not found: $Game"
}
if (Get-Process victory -ErrorAction SilentlyContinue) {
    Write-Host "victory.exe is already running." -ForegroundColor Yellow
    exit 1
}

# Clear inherited VICTORY_* except path overrides (keeps default save & cache)
$keep = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_CACHE_DIR', 'VICTORY_DATA_DIR'
Get-ChildItem Env:VICTORY_* -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin $keep } | ForEach-Object { Remove-Item "Env:$($_.Name)" }

$gameDir = Split-Path -Parent (Resolve-Path -LiteralPath $Game)
$set = [ordered]@{
    VICTORY_GAME_DIR             = $gameDir
    VICTORY_PIPELINE_BOOK        = '1'
    VICTORY_LOG                  = 'info'
    VICTORY_FRAME_INTERVAL_MS    = '16.667'

    # RTX 3070 8GB VRAM budget + Scarlett page pool (-1.2 GB texture VRAM)
    VICTORY_DYNAMIC_SLOTS        = '524288'
    VICTORY_MAX_PRELUDES         = '32'
    VICTORY_CARD_BUFFERS_MB      = "$CardBuffersMB"
    VICTORY_CARD_WINDOWS_MB      = "$CardWindowsMB"
    VICTORY_TEXTURE_MIP_DROP     = "$MipDrop"
    VICTORY_TEXTURE_ROOM_PERCENT = "$Textures"
    VICTORY_PAGE_POOL            = '1'
    VICTORY_LEVELS_ON_DEMAND     = '0'

    # Scarlett CPU submit & upload wins (+ 3050 Nsight A/B tweaks)
    VICTORY_WAIT_RESIDENT        = '0'
    VICTORY_JOIN_COPIES          = '0'
    VICTORY_REFRESH_ONCE         = '1'
    VICTORY_CARD_REHASH_RUNS     = '1'
    VICTORY_BACK_OWN_VIEW        = '1'
    VICTORY_WIDE_MERGE           = '1'
    VICTORY_MIRROR_FAST          = '1'
    VICTORY_PIPELINE_WAIT_MS     = '20'
    VICTORY_ASYNC_SUBMIT         = '1'
    VICTORY_QUEUE2               = '1'
    VICTORY_INDIRECT_WINDOW      = '1'
    VICTORY_TEXTURE_NO_WAIT      = '1'
    VICTORY_COPY_PLAIN           = '1'
    VICTORY_WIDE_TEXTURES        = '1'
    VICTORY_INDIRECT_GATHER      = '1'
    VICTORY_LATE_WAIT_LISTS      = '1024'
    VICTORY_CARD_FILLS_BATCH     = '0'
    VICTORY_GATHER_DISPATCH      = '0'
    VICTORY_RELAY                = "$Relay"
    VICTORY_LAND_THREADS         = "$LandThreads"
    # -LandSkip: pieces a fetch already holds as they are now are left out of the merge.
    VICTORY_LAND_SKIP            = "$([int][bool]$LandSkip)"
    VICTORY_INPLACE              = "$InPlace"
    VICTORY_WC_BAR               = "$([int][bool]$WcBar)"
    VICTORY_WC_BAR_TRY           = "$([int][bool]$WcBar)"
    VICTORY_WIDE_BACK            = '1'
    VICTORY_RELAY_COPY           = '1'
    VICTORY_CARD_STEPS           = '2'
    VICTORY_INDIRECT_BATCH       = '2'
    VICTORY_MAP_THREADS          = '1'
    VICTORY_CARD_AWAKE           = '0'
    VICTORY_SHOW_AFTER           = '1'
    VICTORY_JOIN_PARTS           = '8'
    VICTORY_UPLOAD_AHEAD         = '1'
    VICTORY_CARD_BUFFERS_MIN_KB  = '64'
    VICTORY_POOL_DISCARD         = '1'
    VICTORY_FILL_TITLE           = '1'
    VICTORY_PARTIAL_DELTA        = '1'
    VICTORY_BAKE_DELTA           = '1'
    VICTORY_MAP_LOCK_FINE        = '1'
    VICTORY_POOL_CAP             = '1'
    VICTORY_TABLE_MEMO           = '1'
    VICTORY_LIST_ALIAS_EXACT     = '1'
    VICTORY_LIST_HOLD            = '1'
    VICTORY_EARLY_TEXTURES_MS    = '40'
    VICTORY_BAKE_TEXTURES_MS     = '10000'
    VICTORY_HEAP_PASS_MAX        = '0'
    VICTORY_HEAP_CHANGED_MAX     = '0'
    VICTORY_LEAVE_OUT            = '02384a60fda6f2d0'
    VICTORY_WC_NO_BACK           = '1'
    VICTORY_WC_NO_BACK_MIN_KB    = '1024'
    VICTORY_SYNC_IN_PLACE        = '1'
    VICTORY_SPANS_QUICK          = '1'
    VICTORY_SYNC_FINE            = '1'
    VICTORY_HEAP_SYNC_FIRST      = '1'
    VICTORY_HEAP_SYNC_AT_SUBMIT  = '1'
    VICTORY_SOFT_VIEWS           = 'copies'
    VICTORY_SAMPLERS_MADE        = '1'
    VICTORY_TABLE_NAMED_ONLY     = '1'
    VICTORY_QUEUE_MARKS          = '1'
    VICTORY_PORT_CONSTANTS       = '1'
    VICTORY_EARLY_DEPTH          = '1'

    # CPU, written in rather than left to the defaults of the two places that hold it:
    #  - crates/victory-loader/src/console_insn.rs patches the console's own CPU instructions the
    #    first time each faults: `monitorx` -> a 3-byte no-op, `mwaitx` -> `pause` + no-op, and a
    #    `clzero` loop -> the same loop with plain 64-byte stores (25,000 exceptions a second,
    #    2,100 a frame, run cpu-5). The memory answers are remembered per thread, so a fault does
    #    not walk the pages of a 0.6-2.2 GB heap again (2-9 ms there, 89 ms in the 6.2 GB pool).
    #  - crates/victory-gpu/src/cores.rs raises the helper threads to above-normal priority (port
    #    of trustno1-coder/VIctory-NVIDIA 80c70b7 via clankenjoyer/scarlet-fps f52eefb):
    #    land.rs' `Pool::help` and shadow.rs' `workers` call `Priority::keep()` before each job.
    VICTORY_HELPER_PRIORITY      = '1'
    VICTORY_PATCH_WAITS          = '1'
    VICTORY_PATCH_CLZERO         = '1'
    VICTORY_CLZERO_ASK           = '0'

}
if ($Hooks) {
    $set.VICTORY_GPU_ONLY = '1'
    $set.VICTORY_KNOWN_WRITES = '1'
}
# Measured on this machine (RTX 3080, 16C/24T), same scene, VICTORY_REFRESH_SPLIT=1:
# pages the journal alone answers need no write-watch ask and no guard re-arm, and the asks are the
# dearest thing the submitting thread does after the copies themselves.
#   without: asks 29.1 ms, guards 21.6 ms of them, walks 16.7 ms, texture refreshes in front 16.5 ms
#   with:    asks 15.6 ms, guards 10.0 ms of them, walks  8.1 ms, texture refreshes in front  7.8 ms
#   frame 79.6 ms -> 69.9 ms, 12.6 -> 14.3-15.0 fps.
if (-not $NoGpuOnly) {
    $set.VICTORY_GPU_ONLY = '1'
    $set.VICTORY_KNOWN_WRITES = '1'
}
if ($ProbeRays -and -not $RayTracing) {
    $set.VICTORY_PROBE_RAYS = '1'
    $set.VICTORY_PLANE_NOW = '1'
} elseif (-not $RayTracing) {
    # The estimate of indirect light the stand-in paints where the title's rays
    # found nothing. With the structure builder off every ray misses, so the
    # estimate is what rooms are lit by: that is the white haze indoors (the
    # fork this comes from put it as "White, hazy rooms explained and tamed: the
    # title's ray tracing was running with its structure builder off, so every
    # ray missed"). Off by default now; `-Haze` turns it on with `-Ambient` /
    # `-AmbientAir`, and `-NoHaze` keeps the old meaning (it is already off).
    if ($Haze -and -not $NoHaze) {
        $set.VICTORY_AMBIENT = "$Ambient"
        $set.VICTORY_AMBIENT_AIR = "$AmbientAir"
    } else {
        # Unset, not 0: an empty VICTORY_AMBIENT is `Set::Off` (the pass never
        # runs), where "0" is an estimate of zero that would paint the rooms
        # black instead of leaving the title's own light. An empty
        # VICTORY_AMBIENT_AIR is the title's own air.
        $set.VICTORY_AMBIENT = ''
        $set.VICTORY_AMBIENT_AIR = ''
    }
}
# The title's ray-tracing structure builder (`-Bvh` alone: rays can be traced
# without turning the rest of the ray path on). Where it is off, thousands of
# draws a frame are dropped for the missing structure and the picture shows
# white-outs with black holes.
if ($RayTracing -or $Bvh) { $set.VICTORY_BVH_BUILDER = '1' }

# The form a console wave64 program is translated to. Unset, cool_fox's forms win where
# they translate and the exact paired form only takes what nothing else did; the 14
# CS_ShadowRenderTiled* programs then run the approximate forms over 32-lane halves
# (black 16x16 tiles on lit surfaces, upstream issue #62).
if ($PairsFirst) { $set.VICTORY_WAVE_PAIRS_FIRST = '1' }
if ($NoDeepSkips) { $set.VICTORY_WAVE_DEEP_SKIPS = '0' }
if ($ShaderOpt -ge 0) { $set.VICTORY_SHADER_OPT = "$ShaderOpt" }

# Open water: the title's two 64-lane water programs (5dc3b25986622949, 6f225b641c5b0708).
#
# Measured 2026-11-28 on this machine: every form but these two left refused them (converter
# shader.dxil v1: GFX10 code at 0x0: no wave32 lowering for this wave64 program) and 6f22 got no
# pipeline at all, so the water surface ran unshaded = black. Two switches, both named by program,
# give them a form:
#   - their sums are taken under a partial mask (WaveActiveSum over doubles the title counts in),
#     which the translator refuses unless the program is named: VICTORY_WAVE_DIVERGENT_ONLY;
#   - they stay out of the wave-wide form, whose half-wave sums painted 16x16 patches on open
#     water: VICTORY_WAVE_WIDE_NOT.
# Both lists name the two programs only. Given to every program the same gates make the whole
# world flicker (a sum over the wrong lanes), measured 2026-11-28.
#
# The other two water programs (926c46bab3b86bd6, a10179ab7eda0dc3) translate only in the
# wave-wide form, so they are added to it one at a time rather than narrowing the form to them
# (VICTORY_WAVE_WIDE_ONLY would leave every other program without the form it needs):
# VICTORY_WAVE_WIDE_ALSO.
#
# The paired form is NOT forced on every program: its half-wave reductions add up in a
# different order (lower.rs, join_halves), enough to change a shadow tile's classification byte.
# -PairsFirst asks for it; per program it is VICTORY_WAVE_PAIRS_ONLY.
if (-not $NoWaterFix) {
    # (2026-11-29) On a host of 32-lane waves the crate leaves these two programs out by itself
    # (pipeline/make.rs `water_light_left_out`): no dark tiles, water darker and bluer. This is
    # what the NVIDIA fork that runs them through whole-wave loops and LDS first-init settled on
    # too. -WaterLight sets VICTORY_WATER_LIGHT=1 to run them again, with the wave lists below.
    if ($WaterLight) { $set.VICTORY_WATER_LIGHT = '1' }
    # 5dc3b25986622949 = the water surface's volumetric, 6f225b641c5b0708 = the body under it.
    $water = '5dc3b25986622949,6f225b641c5b0708'
    $set.VICTORY_WAVE_WIDE_NOT = $water
    $set.VICTORY_WAVE_DIVERGENT_ONLY = $water
    # Measured 2026-11-28: every route that gets these two translated puts 16x16 dark tiles
    # back — the wave-wide form (which the translator's own comment at emit/mod.rs:1064 asks
    # for: "widened, they translate ... no volumetric light or fog on NVIDIA") and the
    # approximate first-lane and mask readings alike. Left refused, the surface and the
    # underwater body keep their colour and no tiles appear, at the cost of the volumetric
    # light and fog these two compute. Both lists stay empty until the partial-mask exchange
    # is exact.
    $set.VICTORY_WAVE_FIRSTLANE_ONLY = ''
    $set.VICTORY_WAVE_MASK_ONLY = ''
    $set.VICTORY_WAVE_FLOAT_TREE_ONLY = ''
    $set.VICTORY_WAVE_PAIRS_ONLY = ''
    $set.VICTORY_WAVE_WIDE_ALSO = 'a10179ab7eda0dc3,926c46bab3b86bd6'
    # -WaterExact: the exact forms the tree gained on 2026-11-28 for exactly these two programs,
    # which is what has to hold before the two lists above can stay filled:
    #   VICTORY_WAVE_FLOAT_TREE_ONLY  every 32-bit float wave sum is built as the console's
    #     balanced tree over the lanes in their order (lower.rs `float_tree`), so a sum that
    #     feeds a classification byte rounds the way the console rounds it;
    #   VICTORY_WAVE_PAIRS_ONLY       the paired form (one console wave per host wave), whose
    #     reductions then exchange the halves instead of widening the loop;
    #   VICTORY_WAVE_FIRSTLANE_ONLY   a first lane read under a partial mask;
    #   VICTORY_WAVE_MASK_ONLY        a ballot / mask read under a partial mask.
    # With the trace on, every shape one of them takes prints one WAVE-TRACE line, so a run that
    # still shows tiles says which reading it came from. If the water is clean with all four on,
    # the four lists belong above as defaults and the comment there is what changes.
    if ($WaterExact) {
        $set.VICTORY_WAVE_FLOAT_TREE_ONLY = $water
        $set.VICTORY_WAVE_PAIRS_ONLY = $water
        $set.VICTORY_WAVE_FIRSTLANE_ONLY = $water
        $set.VICTORY_WAVE_MASK_ONLY = $water
        $set.VICTORY_WAVE_TRACE = '1'
        $set.VICTORY_WAVE_WHY = '1'
    }
}

foreach ($k in $set.Keys) { Set-Item -Path "Env:$k" -Value $set[$k] }

# DLSS (NVIDIA Streamline): the title's FidelityFX upscaling is done by DLSS
# instead, in the same place of the same command list. The DLLs are not in
# this repository: scripts\get-nvidia-sdks.ps1 fetches them into
# nvidia-sdk\Streamline\bin\x64 (or point -StreamlineDir at your own).
if ($DLSS -or $FrameGen) {
    $dir = if ($StreamlineDir) { $StreamlineDir } else { Join-Path $root 'nvidia-sdk\Streamline\bin\x64' }
    if (-not (Test-Path -LiteralPath (Join-Path $dir 'sl.interposer.dll'))) {
        Write-Host "DLSS: no sl.interposer.dll under $dir - run scripts\get-nvidia-sdks.ps1 first; the title's own upscaling will be used" -ForegroundColor Yellow
    }
    $set.VICTORY_STREAMLINE_DIR = $dir
}
if ($DLSS) {
    $set.VICTORY_DLSS = '1'
    if ($DLSSMode) { $set.VICTORY_DLSS_MODE = $DLSSMode }
    if ($DLSSTune) { $set.VICTORY_DLSS_PRESET = $DLSSTune }
}
if ($FrameGen) {
    # Frame generation runs on the submission line: it needs VICTORY_THIN or
    # the async submit path, so turn the latter on with it.
    $set.VICTORY_FRAMEGEN = '1'
    if (-not $set.Contains('VICTORY_ASYNC_SUBMIT')) { $set.VICTORY_ASYNC_SUBMIT = '1' }
}
foreach ($k in @('VICTORY_STREAMLINE_DIR', 'VICTORY_DLSS', 'VICTORY_DLSS_MODE', 'VICTORY_DLSS_PRESET', 'VICTORY_FRAMEGEN')) {
    if ($set.Contains($k)) { Set-Item -Path "Env:$k" -Value $set[$k] }
}
if ($DLSS -or $FrameGen) { Write-Host ("DLSS: {0} dir={1}" -f ($set.VICTORY_DLSS -eq '1'), $set.VICTORY_STREAMLINE_DIR) }

# Lab: extra switches for one experiment, "K=V;K2=V2"
if ($Extra) {
    foreach ($pair in $Extra.Split(';')) {
        if (-not $pair.Trim()) { continue }
        $kv = $pair.Split('=', 2)
        Set-Item -Path "Env:$($kv[0].Trim())" -Value $kv[1].Trim()
        Write-Host "extra: $($kv[0].Trim())=$($kv[1].Trim())"
    }
}

if ($Prewarm) {
    Write-Host "Prewarming shaders and pipelines..." -ForegroundColor Cyan
    & $exe shaders $gameDir
    & $exe warm
}

$runsDir = Join-Path $root 'runs'
New-Item -ItemType Directory -Force -Path $runsDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$label = if ($Tag) { "$Tag-" } else { '' }
$logPath = Join-Path $runsDir "3070-$label$stamp.log"

Write-Host "=== victory-scarlett RTX 3070 8GB (release, $Console, MipDrop=$MipDrop, Textures=$Textures%, PagePool=1) ===" -ForegroundColor Green
Write-Host "Log: $logPath"
$ErrorActionPreference = 'Continue'
if ($Seconds -gt 0) {
    # Timed run through Tee so the log is line-flushed and survives the kill.
    $killer = Start-Job -ScriptBlock {
        param($sec)
        Start-Sleep -Seconds $sec
        Get-Process victory -ErrorAction SilentlyContinue | ForEach-Object {
            Write-Host "timed stop: PID $($_.Id) WS $([int]($_.WorkingSet64 / 1MB)) MB"
            Stop-Process -Id $_.Id -Force
        }
    } -ArgumentList $Seconds
    # cmd's own redirection: raw bytes, no PowerShell line formatting (Tee truncates long lines)
    & cmd.exe /c "`"$exe`" run `"$Game`" --execute --console $Console > `"$logPath`" 2>&1"
    Stop-Job $killer -ErrorAction SilentlyContinue
    Remove-Job $killer -Force -ErrorAction SilentlyContinue
    exit 0
}
& $exe run $Game --execute --console $Console 2>&1 | Tee-Object -FilePath $logPath
exit $LASTEXITCODE
