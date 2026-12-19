# displaywatch

[![CI](https://github.com/HMawa/displaywatch/actions/workflows/ci.yml/badge.svg)](https://github.com/HMawa/displaywatch/actions/workflows/ci.yml)

A lightweight Windows black-box recorder for intermittent screen flashes and brief blackouts.

When your screen flashes black for a moment, you usually cannot tell whether the GPU driver,
the display mode, the cable, or the power supply caused it. **displaywatch** runs silently in
the background and writes a timestamped line for every state transition it sees, so the next
flash can be matched against what actually happened on the machine.

Pure Windows PowerShell 5.1 + a small inline C# P/Invoke block. No dependencies, no installer,
no administrator rights required.

## Features

- **Power state** — AC / battery transitions (`GetSystemPowerStatus`)
- **Display mode** — resolution, refresh rate, colour depth (`EnumDisplaySettings`), sampled every 300 ms
- **Display topology** — active monitors attached to the desktop (`EnumDisplayDevices`); catches hot-plug, re-enumeration and MUX switches
- **Screen darkness detection** — samples an 80×80 patch in the center of the primary screen; reports black-screen entry and duration
- **Display stack stall detection** — notices when the sampling loop or the screen capture blocks for seconds (a strong signal that the display stack hung)
- **GPU state** — P-state, power draw, clocks, temperature and PCIe link via `nvidia-smi` (optional; skipped if absent)
- **Windows event mirror** — polls the System log for power / display / GPU events (`Kernel-Power`, `nvlddmkm`, `Display`, `WHEA`, `Kernel-PnP`, `Dxgk`, ...)
- **Log analyzer** — summarizes true flashes, duration histogram and stall events

## Requirements

- Windows 10 / 11
- Windows PowerShell 5.1 (built in) or PowerShell 7
- Optional: NVIDIA driver with `nvidia-smi.exe` on `PATH` for GPU telemetry

## Files

| File | Purpose |
|---|---|
| `displaywatch.ps1` | The recorder |
| `start-hidden.cmd` | Start the recorder in the background (minimized window) |
| `visible-run.cmd` | Foreground test run for 60 seconds, then exit |
| `install-autostart.cmd` | Register logon autostart under `HKCU\...\Run` (no admin needed) |
| `uninstall-autostart.cmd` | Remove the autostart entry |
| `analyze-log.ps1` / `analyze.cmd` | Summarize an existing `displaywatch.log` |
| `README.md` | This file |

## Quick start

1. Download this repository (or copy the files) to a folder of your choice.
2. Double-click **`visible-run.cmd`**. A console window prints log lines and exits after 60 seconds.
   If you see `=== displaywatch v1.0 starting ...` and a `· HEARTBEAT` line, it works.
3. Double-click **`start-hidden.cmd`** to run it in the background.
4. Optional: double-click **`install-autostart.cmd`** to start it automatically at every logon.
5. When the screen flashes, open the log or double-click **`analyze.cmd`**.

> The recorder enforces a single instance (mutex), so starting it twice will simply exit the second copy.

## Log format

Every line begins with `HH:mm:ss.fff` local time.

| Marker | Meaning |
|---|---|
| `★POWER:` | AC/battery state changed |
| `★MODE:` | Resolution / refresh rate / colour depth changed |
| `★TOPOLOGY:` | Set of active monitors changed |
| `★GPU:` | GPU P-state changed |
| `★SCREEN DARK:` | The sampled center of the screen went black |
| `★SCREEN BACK:` | Screen became visible again; includes the dark duration in ms |
| `★★LOOP STALL:` | The sampling loop was blocked for N ms |
| `★★CAPTURE STALL:` | A single screen capture took N ms |
| `☆EVENT` | A new matching Windows System event, with the system's exact timestamp |
| `· HEARTBEAT` | Emitted every 30 minutes to prove the process is alive |
| `· GPU FULL LOAD` | 60-second baseline while the GPU is in P0 |

### Reading the evidence

- `SCREEN DARK` **without** `LOOP STALL` → the compositor output itself went black; suspect the driver, a mode reset or HDR handling.
- `LOOP STALL` **without** `SCREEN DARK` → the desktop was still rendering while the panel went black; suspect the panel, eDP cable or backlight.
- `SCREEN BACK ... dark for <3 s` are true flashes. Durations `>60 s` are almost always the screen being off or you being away.

## Options

```
powershell -NoProfile -ExecutionPolicy Bypass -File displaywatch.ps1 `
    -OutFile        <path>   # log path, default: displaywatch.log next to the script
    -IntervalMs     300      # state sampling interval (ms)
    -GpuEverySec    3        # seconds between nvidia-smi polls
    -ScreenEveryMs  400      # screen-darkness sampling interval (ms)
    -DurationSec    0        # 0 = run forever; N = exit after N seconds
```

## Notes and limitations

- Screen-darkness detection can produce false positives when the screen content itself is dark
  (for example a full-screen black scene). `LOOP STALL` and `TOPOLOGY` changes are more reliable.
- GPU telemetry requires `nvidia-smi.exe` (`%SystemRoot%\System32\nvidia-smi.exe`); without it the
  GPU fields show `nvidia-smi missing` and everything else keeps working.
- The script must be saved as **UTF-8 with BOM**. Windows PowerShell 5.1 otherwise mis-parses
  non-ASCII characters and fails with `Missing ')' in function parameter list`.
- Logs can grow over time; `displaywatch.log` is ignored by git.

## License

MIT — see [LICENSE](LICENSE).
