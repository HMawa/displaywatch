# analyze-log.ps1 — Summarizes a displaywatch.log: true flashes, duration histogram,
# and display-stack stalls.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File analyze-log.ps1
#        powershell -NoProfile -ExecutionPolicy Bypass -File analyze-log.ps1 -LogFile "D:\path\displaywatch.log"
param(
    [string]$LogFile = (Join-Path $PSScriptRoot 'displaywatch.log')
)

if (-not (Test-Path -LiteralPath $LogFile)) {
    Write-Host "Log file not found: $LogFile" -ForegroundColor Red
    Write-Host "Run start-hidden.cmd first so the recorder can collect data." -ForegroundColor Yellow
    exit 1
}

$lines = Get-Content -LiteralPath $LogFile -Encoding UTF8
if ($null -eq $lines) { $lines = @() }

Write-Host ""
Write-Host ("Log: " + $LogFile) -ForegroundColor Cyan
Write-Host ("Lines: " + $lines.Count)

$starts = @($lines | Where-Object { $_ -match 'displaywatch v\S+ starting' })
Write-Host ("Recorder starts: " + $starts.Count)

# ---- screen dark / back ----
$recover = @()
foreach ($l in $lines) {
    if ($l -match 'SCREEN BACK:.*dark for (\d+)ms') { $recover += [int]$Matches[1] }
}
$darkN = @($lines | Where-Object { $_ -match 'SCREEN DARK' }).Count
$realN = @($recover | Where-Object { $_ -lt 3000 }).Count
$midN  = @($recover | Where-Object { $_ -ge 3000 -and $_ -le 60000 }).Count
$offN  = @($recover | Where-Object { $_ -gt 60000 }).Count

Write-Host ""
Write-Host "===== Screen blackouts =====" -ForegroundColor Green
Write-Host ("SCREEN DARK events: " + $darkN)
Write-Host ("SCREEN BACK events: " + $recover.Count)
Write-Host ("  Real flashes <3s:      " + $realN) -ForegroundColor Yellow
Write-Host ("  Medium 3s~60s:         " + $midN)
Write-Host ("  Screen off / away >60s: " + $offN)

if ($recover.Count -gt 0) {
    Write-Host ""
    Write-Host "Duration histogram (seconds):" -ForegroundColor Green
    $buckets = @(
        @{ N = '0.0 - 0.2'; Lo = 0;     Hi = 200 },
        @{ N = '0.2 - 0.5'; Lo = 200;   Hi = 500 },
        @{ N = '0.5 - 1.0'; Lo = 500;   Hi = 1000 },
        @{ N = '1.0 - 3.0'; Lo = 1000;  Hi = 3000 },
        @{ N = '3.0 - 10';  Lo = 3000;  Hi = 10000 },
        @{ N = '10 - 60';   Lo = 10000; Hi = 60000 },
        @{ N = '>60';       Lo = 60000; Hi = [int]::MaxValue }
    )
    foreach ($b in $buckets) {
        $c = @($recover | Where-Object { $_ -ge $b.Lo -and $_ -lt $b.Hi }).Count
        if ($c -gt 0) {
            $bar = ('#' * [Math]::Min(60, $c))
            Write-Host ("  {0,10}  {1,4}  {2}" -f $b.N, $c, $bar)
        }
    }
    $short = @($recover | Where-Object { $_ -lt 60000 })
    if ($short.Count -gt 0) {
        $minMs = ($short | Measure-Object -Minimum).Minimum
        $maxMs = ($short | Measure-Object -Maximum).Maximum
        $avgMs = [int](($short | Measure-Object -Average).Average)
        $medMs = @($short | Sort-Object)[[int]($short.Count / 2)]
        Write-Host ("  min " + $minMs + "ms / median " + $medMs + "ms / avg " + $avgMs + "ms / max " + $maxMs + "ms  (only blackouts <60s)")
    }

    Write-Host ""
    Write-Host "Last 10 blackout durations (ms):" -ForegroundColor Green
    $last = @($recover | Select-Object -Last 10)
    Write-Host ("  " + ($last -join ', '))
}

# ---- display stack stalls ----
Write-Host ""
Write-Host "===== Display stack stalls =====" -ForegroundColor Green
$stallsRaw = @()
foreach ($l in $lines) {
    if ($l -match '^(\d\d:\d\d:\d\d\.\d\d\d)\s+★★LOOP STALL (\d+)ms') {
        $stallsRaw += [pscustomobject]@{ T = $Matches[1]; Ms = [int]$Matches[2] }
    }
}
$stalls = @($stallsRaw | Where-Object { $_.Ms -le 60000 })
$sleeps = @($stallsRaw | Where-Object { $_.Ms -gt 60000 })
$blocks = @($lines | Where-Object { $_ -match '★★CAPTURE STALL' })
Write-Host ("LOOP STALL events: " + $stalls.Count)
Write-Host ("CAPTURE STALL events: " + $blocks.Count)
if ($sleeps.Count -gt 0) {
    Write-Host ("(" + $sleeps.Count + " long gaps >60s excluded: sleep / hibernate / suspend)") -ForegroundColor DarkGray
}
if ($stalls.Count -gt 0) {
    $big = @($stalls | Where-Object { $_.Ms -ge 3000 } | Sort-Object Ms -Descending | Select-Object -First 10)
    if ($big.Count -gt 0) {
        Write-Host "Longest stalls:" -ForegroundColor Yellow
        foreach ($s in $big) { Write-Host ("  " + $s.T + "  " + $s.Ms + "ms") }
    }
}

# ---- state transitions ----
Write-Host ""
Write-Host "===== State transitions =====" -ForegroundColor Green
$pat = @(
    @{ N = 'Power changes';    P = '★POWER' },
    @{ N = 'Mode changes';     P = '★MODE' },
    @{ N = 'Topology changes'; P = '★TOPOLOGY' },
    @{ N = 'GPU state changes'; P = '★GPU' },
    @{ N = 'System events';    P = '☆EVENT' },
    @{ N = 'Heartbeats';       P = '· HEARTBEAT' }
)
foreach ($p in $pat) {
    $c = @($lines | Where-Object { $_ -match [regex]::Escape($p.P) }).Count
    Write-Host ("  {0,-20} {1}" -f $p.N, $c)
}

Write-Host ""
Write-Host "Hint: SCREEN DARK without LOOP STALL -> compositor/driver side; LOOP STALL without SCREEN DARK -> panel/eDP side." -ForegroundColor DarkGray
Write-Host ""
