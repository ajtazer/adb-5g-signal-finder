# 5G Signal Finder (ADB, no root)

A live, color-coded 5G/4G signal strength finder for Android phones — over plain `adb`, no root, no bootloader unlock, no app install. Walk around your house with your phone, watch your laptop, find the spot where 5G actually holds.

```
Signal Finder  —  21:03:21
made by Tazer @ Pahaad
========================================

  SIGNAL:  76/100  GOOD        [5G NR]
  [##################......]

  Trend: ▲ getting better

  raw: RSRP -89 dBm | quality -9 dB | SINR/SNR 18 dB
  cell: PCI 426, band n78

  Best 5G NR : 76/100 at 21:03:19 (PCI 426)
  Best 4G LTE: not seen yet

  Ctrl+C to stop.
```

## The story

I was working from home from my village on a hill station, during monsoon season, on a realme phone with a Jio True5G SIM. 5G kept flickering in and out depending on which corner of the house I was standing in, and there was no good way to tell *where* it was actually strongest — the status bar icon just shows a "5G" glyph with barely any resolution, and it lies to you constantly (shows 5G even when you're technically on LTE with NSA anchoring).

It started as a much bigger idea: force the phone into **NR-only mode** so it would never silently fall back to 4G. We went pretty deep down that path with Claude — reading build props, decoding the phone's actual `TelephonyManager` allowed-network-types bitmask (turned out to be `916479`, which decodes bit-for-bit against AOSP's `1<<(type-1)` RAT constants), poking at `cmd phone set-allowed-network-types-for-users`, watching `logcat` for the internal validation errors. Every attempt to force NR-only either got rejected by the OEM's custom validation (`"user set wrong networkTypes!"`) or failed silently — Realme/Oppo's telephony stack has its own guardrails on top of stock Android that don't line up cleanly with the public API, at least on this build. Nothing was ever actually changed on the device; every experiment was read-only or a verified no-op.

So we changed the goal: instead of *forcing* 5G, just help me *find* it. That's a much simpler, much safer problem — read live signal strength over `adb`, do it fast enough to walk around with, and make the numbers make sense without needing a radio engineering background.

What came out of that:
- Realized the phone's own `dumpsys telephony.registry` exposes `RSRP`/`RSRQ`/`SINR` per active cell, live, no permissions drama since `adb shell` already has read access
- First draft was slow (pulling the whole multi-KB telephony dump every second over the phone's own hotspot) and had broken ANSI colors (a classic bash gotcha — `RED='\033[0;31m'` in single quotes is literal text, not an escape byte)
- Fixed both, then simplified 3 separate dB meters into one 0–100 score with a plain-English label, because nobody standing in a doorway in the rain wants to mentally convert dBm into "is this good"
- Added a smoothed trend arrow (▲/▼) so you know if your last step actually helped, without needing to read raw numbers at all
- Split "best spot" tracking into 5G vs 4G separately, since a strong LTE reading was burying genuinely good 5G spots in the same "best" slot

End result: point your laptop at your phone over `adb`, walk around, watch the score climb.

## What it actually reads

Everything comes from `dumpsys telephony.registry`, filtered **on the phone itself** (not pulled in full over the wire) for two lines: the serving cell's `mSignalStrength=` block and its `mCellIdentity=` block. From there:

- **RSRP** (Reference Signal Received Power) — raw signal strength in dBm. Closer to 0 = stronger.
- **RSRQ** (Reference Signal Received Quality) — how clean the signal is relative to noise/interference.
- **SINR / RS-SNR** — signal-to-interference-plus-noise ratio. This is the number that best predicts actual throughput.
- **PCI** (Physical Cell ID) + band — which specific cell/tower you're camped on, so you can tell when you've walked far enough to hand off to a different cell.

These get combined into a single 0–100 score (60% weight on RSRP, 40% on SINR) with a label: EXCELLENT / GOOD / FAIR / WEAK / VERY WEAK.

The script also detects whether your *primary* connection is actually 5G NR or has silently fallen back to 4G LTE at that exact moment (this happens more than the status bar lets on) and labels it honestly instead of showing a blank/wrong reading.

## Requirements

- Android phone with **USB debugging enabled** (Settings → About Phone → tap Build Number 7 times → Developer Options → USB Debugging)
- `adb` (Android Platform Tools) installed on your laptop — `brew install android-platform-tools` on macOS
- No root, no bootloader unlock, no app install on the phone

## How to use it

### 1. Connect over USB first

```bash
adb devices -l
```

You should see your device listed. If it says "unauthorized," check your phone screen and accept the RSA key prompt.

### 2. (Optional but recommended) Switch to wireless ADB so you can actually walk around

USB is faster (~10ms per query vs ~150-300ms over Wi-Fi), but it obviously tethers you to the laptop, which defeats the point of walking around to find a signal. Go wireless:

```bash
adb tcpip 5555
```

Find your phone's IP — easiest is your phone's own mobile hotspot if your laptop is connected to it (check Settings → Hotspot, or run `adb shell ip addr show wlan0` if it's on regular Wi-Fi), then:

```bash
adb connect <phone-ip>:5555
```

Example: `adb connect 10.213.86.249:5555`

If it ever drops (you walked out of range), just run `adb connect <phone-ip>:5555` again — no need to touch the USB cable.

### 3. Run the script

```bash
git clone https://github.com/ajtazer/adb-5g-signal-finder.git
cd adb-5g-signal-finder
chmod +x signal-finder.sh

# if only one device is connected (USB or wireless), no argument needed:
./signal-finder.sh

# if you have both USB and wireless connected, or multiple devices, specify the serial:
./signal-finder.sh 10.213.86.249:5555

# or via env var:
ADB_DEVICE=10.213.86.249:5555 ./signal-finder.sh
```

Now walk around. Watch the SIGNAL score and the trend arrow — that's it. `Ctrl+C` to stop.

## Notes / limitations

- Works on any phone Android exposes `dumpsys telephony.registry` on (should be basically all of them via `adb shell`, no special permission needed for `adb`).
- The 0-100 scoring thresholds were tuned against real NR/LTE ranges but are a heuristic, not a spec — treat it as "higher is better," not a certified measurement.
- Wireless ADB over your phone's own hotspot has a practical range limit (same as any Wi-Fi hotspot, ~10-15m indoors) — the ADB link will usually drop before the actual cellular signal does.
- This tool only *reads* signal data. It doesn't change any network settings on your device.

## License

MIT
