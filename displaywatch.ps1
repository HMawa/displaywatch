# displaywatch.ps1 — Records power state, display mode, display topology, GPU state,
# screen darkness and Windows display-related events, to correlate a black-screen
# flash with what actually happened on the machine at that moment.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\displaywatch.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\displaywatch.ps1 -DurationSec 60
#
# Log markers:
#   ★POWER / ★MODE / ★TOPOLOGY / ★GPU  -> state transitions sampled every 300 ms
#   ☆EVENT                               -> new System event log entries, polled every 5 s
#   ★SCREEN DARK / ★SCREEN BACK          -> screen center brightness detection
#   ★★LOOP STALL / ★★CAPTURE STALL       -> display stack blocked the sampling loop
#   · HEARTBEAT                          -> every 30 minutes, proves the process is alive
#
# Notes:
#   1) On machines with a Restricted execution policy, run with -ExecutionPolicy Bypass.
#   2) Save this file as UTF-8 with BOM. Windows PowerShell 5.1 otherwise mis-parses
#      non-ASCII text and fails with "Missing ')' in function parameter list".

param(
    [string]$OutFile    = (Join-Path $PSScriptRoot 'displaywatch.log'),
    [int]$IntervalMs    = 300,
    [int]$GpuEverySec   = 3,
    [int]$ScreenEveryMs = 400,
    [int]$DurationSec   = 0
)

# Single-instance guard: two recorders writing the same log would interleave.
$mutex = New-Object System.Threading.Mutex($false, 'Local\displaywatch_singleton')
if (-not $mutex.WaitOne(0)) { exit }

Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;

public class DW
{
    [StructLayout(LayoutKind.Sequential)]
    public struct SYSTEM_POWER_STATUS
    {
        public byte ACLineStatus;
        public byte BatteryFlag;
        public byte BatteryLifePercent;
        public byte SystemStatusFlag;
        public uint BatteryLifeTime;
        public uint BatteryFullLifeTime;
    }
    [DllImport("kernel32.dll")] public static extern bool GetSystemPowerStatus(out SYSTEM_POWER_STATUS s);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DEVMODE
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType;
        public int dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }
    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    public static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DISPLAY_DEVICE
    {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]  public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }
    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    public static extern bool EnumDisplayDevices(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);

    public static string Power()
    {
        SYSTEM_POWER_STATUS s;
        if (!GetSystemPowerStatus(out s)) return "?";
        return "AC=" + s.ACLineStatus + " batt=" + s.BatteryLifePercent + " flag=" + s.BatteryFlag;
    }

    // Resolution@refresh/bpp: changes on HDR toggle, mode switch, driver reset.
    public static string Mode()
    {
        DEVMODE dm = new DEVMODE();
        dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (!EnumDisplaySettings(null, -1, ref dm)) return "?";
        return dm.dmPelsWidth + "x" + dm.dmPelsHeight + "@" + dm.dmDisplayFrequency + "Hz/" + dm.dmBitsPerPel + "bpp";
    }

    // Active monitors attached to the desktop, e.g. "\\.\DISPLAY1:DELA0B1;"
    // A change means the display topology changed (hot-plug, re-enumeration, MUX switch).
    public static string Displays()
    {
        StringBuilder sb = new StringBuilder();
        int cbSize = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
        DISPLAY_DEVICE dd = new DISPLAY_DEVICE();
        dd.cb = cbSize;
        for (uint i = 0; EnumDisplayDevices(null, i, ref dd, 0); i++)
        {
            if ((dd.StateFlags & 0x1) != 0)
            {
                string ad = dd.DeviceName;
                string mons = "";
                DISPLAY_DEVICE mon = new DISPLAY_DEVICE();
                mon.cb = cbSize;
                for (uint j = 0; EnumDisplayDevices(ad, j, ref mon, 0); j++)
                {
                    if ((mon.StateFlags & 0x1) != 0)
                        mons += (mons == "" ? "" : "+") + ShortId(mon.DeviceID);
                    mon.cb = cbSize;
                }
                sb.Append(ad).Append(":").Append(mons).Append(";");
            }
            dd.cb = cbSize;
        }
        return sb.ToString();
    }

    static string ShortId(string id)
    {
        if (string.IsNullOrEmpty(id)) return "?";
        string[] p = id.Split('\\');
        string s = (p.Length > 1) ? p[1] : id;
        return s.Length > 20 ? s.Substring(0, 20) : s;
    }
}
'@

# ---- Screen darkness detection ----
# Samples the brightness of an 80x80 patch in the screen center every 400 ms.
#   - "★SCREEN DARK" in the log  -> even the compositor output went black (mode reset / HDR / driver side)
#   - visible flash, no "★SCREEN DARK" -> compositor fine, so panel / eDP link / backlight side
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
$capBmp  = New-Object System.Drawing.Bitmap(80, 80, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$capG    = [System.Drawing.Graphics]::FromImage($capBmp)
$capRect = New-Object System.Drawing.Rectangle(0, 0, 80, 80)
$capBuf  = New-Object byte[] (80 * 80 * 4)
$capSize = New-Object System.Drawing.Size(80, 80)
$scrB    = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$capX    = [int]($scrB.Width / 2) - 40
$capY    = [int]($scrB.Height / 2) - 40

function Get-ScreenLevel {
    try {
        $capG.CopyFromScreen($capX, $capY, 0, 0, $capSize)
        $d = $capBmp.LockBits($capRect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        [System.Runtime.InteropServices.Marshal]::Copy($d.Scan0, $capBuf, 0, $capBuf.Length)
        $capBmp.UnlockBits($d)
        $mx = 0; $sum = 0; $n = 0
        for ($p = 0; $p -lt $capBuf.Length; $p += 16) {
            $v = [Math]::Max([Math]::Max($capBuf[$p+2], $capBuf[$p+1]), $capBuf[$p])
            if ($v -gt $mx) { $mx = $v }
            $sum += $v; $n++
        }
        return @{ Max = $mx; Mean = [int]($sum / $n) }
    } catch { return $null }
}

function Write-Line([string]$text) {
    $stamp = (Get-Date).ToString('HH:mm:ss.fff')
    $line  = "$stamp  $text"
    Add-Content -Path $OutFile -Value $line -Encoding UTF8
    Write-Host $line
}

function Get-GpuDetail {
    # GPU snapshot at the moment of a black screen: P-state, power, clocks, temp, PCIe link, throttle reasons.
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (-not (Test-Path $smi)) { return '' }
    try {
        $o = & $smi --query-gpu=pstate,power.draw,clocks.gr,clocks.mem,temperature.gpu,utilization.gpu,pcie.link.gen.current,pcie.link.width.current,clocks_throttle_reasons.active --format=csv,noheader,nounits 2>$null
        if ($LASTEXITCODE -eq 0 -and $o) { return ($o -join ' ') }
    } catch { }
    return ''
}

function Get-Gpu {
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (-not (Test-Path $smi)) { return 'nvidia-smi missing' }
    try {
        $o = & $smi --query-gpu=pstate,power.draw,clocks.gr,temperature.gpu --format=csv,noheader,nounits 2>$null
        if ($LASTEXITCODE -eq 0 -and $o) { return ($o -join ' ') }
    } catch { }
    return 'n/a'
}

# Poll new power/display/GPU System events (5 s granularity).
$evtProvider = 'Kernel-Power|nvlddmkm|Display|WHEA|Kernel-PnP|Dxgk|Kernel-Boot|Kernel-General'
function Get-NewEvents {
    param([int]$LastId)
    $out = @()
    $list = @()
    try {
        $list = @(Get-WinEvent -FilterHashtable @{LogName='System';StartTime=(Get-Date).AddMinutes(-9)} -ErrorAction SilentlyContinue)
    } catch { }
    $fresh = @($list | Where-Object { $_.RecordId -gt $LastId } | Sort-Object RecordId)
    foreach ($e in $fresh) {
        if ($e.ProviderName -match $evtProvider) {
            $m = ($e.Message -replace '\s+', ' ')
            if ($m.Length -gt 80) { $m = $m.Substring(0, 80) }
            $out += ("☆EVENT {0} {1}/{2} [{3}] {4}" -f $e.TimeCreated.ToString('HH:mm:ss.fff'), ($e.ProviderName -replace 'Microsoft-Windows-',''), $e.Id, $e.LevelDisplayName, $m)
        }
    }
    $maxId = $LastId
    foreach ($e in $list) { if ($e.RecordId -gt $maxId) { $maxId = $e.RecordId } }
    return @{ Lines = $out; MaxId = $maxId }
}

$prevPower = [DW]::Power()
$prevMode  = [DW]::Mode()
$prevDisp  = [DW]::Displays()
$prevGpu   = Get-Gpu
$lastRecId = 0
try { $lastRecId = (@(Get-WinEvent -FilterHashtable @{LogName='System';StartTime=(Get-Date).AddMinutes(-9)} -ErrorAction SilentlyContinue) | Measure-Object -Property RecordId -Maximum).Maximum } catch { }

Write-Line ("=== displaywatch v1.0 starting interval=${IntervalMs}ms gpu=${GpuEverySec}s screen=${ScreenEveryMs}ms ===")
Write-Line ("initial: {0} | {1} | displays[{2}] | GPU {3}" -f $prevPower, $prevMode, $prevDisp, $prevGpu)

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$lastGpu    = 0
$lastGpuLog = 0
$lastBeat   = 0
$lastEvt    = 0
$lastScreen = 0
$screenDark = $false
$darkStart  = 0
$capFail    = 0
$lastIterMs = 0

while ($true) {
    Start-Sleep -Milliseconds $IntervalMs

    # Loop stall detection: when the display link freezes, the capture thread blocks,
    # which shows up as a multi-second gap between loop iterations. This has proven
    # to be the most reliable automatic signal of a display-stack stall.
    $nowMs = $sw.Elapsed.TotalMilliseconds
    if ($lastIterMs -gt 0) {
        $gapMs = [int]($nowMs - $lastIterMs)
        if ($gapMs -gt ($IntervalMs * 3 + 300)) {
            Write-Line ("★★LOOP STALL {0}ms (display stack blocked)" -f $gapMs)
            $gd = Get-GpuDetail
            if ($gd) { Write-Line ("   └ GPU now: " + $gd) }
        }
    }
    $lastIterMs = $nowMs

    $power = [DW]::Power()
    if ($power -ne $prevPower) {
        Write-Line ("★POWER: {0}  ->  {1}" -f $prevPower, $power)
        $prevPower = $power
    }

    $mode = [DW]::Mode()
    if ($mode -ne $prevMode) {
        Write-Line ("★MODE: {0}  ->  {1}" -f $prevMode, $mode)
        $prevMode = $mode
    }

    $disp = [DW]::Displays()
    if ($disp -ne $prevDisp) {
        Write-Line ("★TOPOLOGY: [{0}]  ->  [{1}]" -f $prevDisp, $disp)
        $prevDisp = $disp
    }

    # System events (every 5 s)
    if ($sw.Elapsed.TotalSeconds - $lastEvt -ge 5) {
        $lastEvt = $sw.Elapsed.TotalSeconds
        $r = Get-NewEvents -LastId $lastRecId
        if ($r.Lines.Count -gt 0) { foreach ($l in $r.Lines) { Write-Line $l } }
        $lastRecId = $r.MaxId
    }

    # GPU (every 3 s by default): always log P-state changes; log a baseline every 60 s while in P0.
    if ($sw.Elapsed.TotalSeconds - $lastGpu -ge $GpuEverySec) {
        $lastGpu = $sw.Elapsed.TotalSeconds
        $gpu = Get-Gpu
        $oldP = ($prevGpu -split ',')[0].Trim()
        $newP = ($gpu     -split ',')[0].Trim()
        if ($gpu -ne $prevGpu -and $oldP -ne $newP) {
            Write-Line ("★GPU: {0}  ->  {1}" -f $prevGpu, $gpu)
            $prevGpu = $gpu
            $lastGpuLog = $sw.Elapsed.TotalSeconds
        } elseif ($newP -match 'P0' -and ($sw.Elapsed.TotalSeconds - $lastGpuLog) -ge 60) {
            Write-Line ("· GPU FULL LOAD: {0}" -f $gpu)
            $prevGpu = $gpu
            $lastGpuLog = $sw.Elapsed.TotalSeconds
        } elseif ($gpu -ne $prevGpu) {
            $prevGpu = $gpu
        }
    }

    # Screen darkness check (every 400 ms by default): samples the compositor output.
    if ($sw.Elapsed.TotalMilliseconds - $lastScreen -ge $ScreenEveryMs) {
        $lastScreen = $sw.Elapsed.TotalMilliseconds
        $capSw = [System.Diagnostics.Stopwatch]::StartNew()
        $lvl = Get-ScreenLevel
        $capMs = [int]$capSw.Elapsed.TotalMilliseconds
        # Capture stall: CopyFromScreen blocks while the display stack is stuck.
        if ($capMs -ge 250) {
            Write-Line ("★★CAPTURE STALL {0}ms (compositor/display stall)" -f $capMs)
            $gd = Get-GpuDetail
            if ($gd) { Write-Line ("   └ GPU now: " + $gd) }
        }
        if ($null -eq $lvl) {
            $capFail++
            if ($capFail -eq 5) { Write-Line "⚠ capture failed 5 times, screen capture may not be permitted here" }
        } elseif ($lvl.Max -lt 12) {
            if (-not $screenDark) {
                $screenDark = $true
                $darkStart = $sw.Elapsed.TotalSeconds
                Write-Line ("★SCREEN DARK: mean={0} max={1}" -f $lvl.Mean, $lvl.Max)
                $gd = Get-GpuDetail
                if ($gd) { Write-Line ("   └ GPU now: " + $gd) }
            }
        } else {
            if ($screenDark) {
                $screenDark = $false
                $dur = [int](($sw.Elapsed.TotalSeconds - $darkStart) * 1000)
                Write-Line ("★SCREEN BACK: mean={0} max={1} dark for {2}ms" -f $lvl.Mean, $lvl.Max, $dur)
            }
        }
    }

    # Heartbeat every 30 minutes, so you can confirm the process is still alive.
    if ($sw.Elapsed.TotalSeconds - $lastBeat -ge 1800) {
        $lastBeat = $sw.Elapsed.TotalSeconds
        Write-Line ("· HEARTBEAT {0} | {1} | GPU {2}" -f $prevPower, $prevMode, $prevGpu)
    }

    if ($DurationSec -gt 0 -and $sw.Elapsed.TotalSeconds -ge $DurationSec) {
        Write-Line "=== DurationSec reached, exiting ==="
        break
    }
}
