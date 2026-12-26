# 5G Signal Finder (ADB, no root)

A live, color-coded 5G/4G signal strength finder for Android phones — over plain `adb`, no root, no bootloader unlock, no app install. Walk around your house with your phone, watch your laptop, find the spot where 5G actually holds.

<img src="images/hill-station.jpg" width="500" alt="Working from a hill station village during monsoon, hunting for signal" />

*It was raining, so I wrapped my phone on a tripod in polythene to keep the 5G hotspot working in the rain.*

🔗 **Live page:** [5g.bihari.xyz](https://5g.bihari.xyz)

## Contents

- [Quick start](#quick-start)
- [Requirements](#requirements)
- [Full setup guide](#full-setup-guide)
- [On-device mode (no laptop, via Termux)](#on-device-mode-no-laptop-via-termux)
- [What the numbers mean](#what-the-numbers-mean)
- [Notes / limitations](#notes--limitations)
- [License](#license)
- [The story behind this](#the-story-behind-this)

## Quick start

In plain words: plug your phone into your laptop, run one script, walk around, watch a number go up and down.

```bash
# 1. Connect your phone (USB cable, USB debugging must be on)
adb devices -l

# 2. Get the script
git clone https://github.com/ajtazer/adb-5g-signal-finder.git
cd adb-5g-signal-finder
chmod +x signal-finder.sh

# 3. Run it
./signal-finder.sh
```

You'll see a live score from 0-100 with a label (GOOD, FAIR, WEAK...) and an arrow telling you if your last move helped. Walk toward the arrow. It compares your last 5 readings with the 5 before, so give a new spot about 10 seconds.

Found a good spot? Press `m` and give it a name. `Ctrl+C` stops and lists the spots you marked, best first.

Want to walk further than your USB cable allows? See [wireless mode](#3-optional-go-wireless-so-you-can-actually-walk-around) below.

## Requirements

- An Android phone with **USB debugging enabled**: Settings → About Phone → tap "Build Number" 7 times → Developer Options → turn on USB Debugging
- `adb` installed on your laptop/PC — on macOS: `brew install android-platform-tools`
- A USB cable (at least to start)
- No root, no bootloader unlock, no app install needed on the phone

## Full setup guide

### 1. Connect over USB

```bash
adb devices -l
```

You should see your device listed. If it says "unauthorized," look at your phone screen and accept the RSA key prompt.

### 2. Run the script

```bash
git clone https://github.com/ajtazer/adb-5g-signal-finder.git
cd adb-5g-signal-finder
chmod +x signal-finder.sh
./signal-finder.sh
```

If exactly one device is connected, that's all you need. If you have more than one device connected (e.g. USB + wireless at the same time), pass the serial explicitly:

```bash
./signal-finder.sh <serial>
# or
ADB_DEVICE=<serial> ./signal-finder.sh
```

(Get the serial from `adb devices -l`.)

Two optional extras:

```bash
SIM=2 ./signal-finder.sh   # dual SIM: read SIM slot 2. Normally it reads the SIM your mobile data is on
SAY=1 ./signal-finder.sh   # say the score out loud when it moves, so you don't have to watch (macOS and Termux)
```

Spots you mark with `m` are also added to `signal-spots.csv` in your home folder, so you can compare walks later.

### 3. (Optional) Go wireless so you can actually walk around

USB is faster per-check (~10ms vs ~150-300ms over Wi-Fi), but it tethers you to the laptop — not great when the whole point is walking around the house to find a signal. Go wireless instead:

```bash
adb tcpip 5555
```

Find your phone's IP — easiest is your phone's own mobile hotspot if your laptop connects to it (check Settings → Hotspot on the phone), or `adb shell ip addr show wlan0` if it's on regular Wi-Fi. Then:

```bash
adb connect <phone-ip>:5555
./signal-finder.sh <phone-ip>:5555
```

Example: `adb connect 10.213.86.249:5555`

If the wireless link drops (you walked out of range), just run `adb connect <phone-ip>:5555` again — no need to touch the cable.

When you're done, switch the phone back with `adb usb`. After `adb tcpip` it keeps listening for adb over the network until you do that or reboot it. (Cable plugged in as well? Then it's `adb -s <phone-ip>:5555 usb`.)

## On-device mode (no laptop, via Termux)

Walking around with a laptop just to watch a terminal isn't exactly convenient. The same script also runs entirely on the phone itself — no adb, no laptop, no cable at all — inside [Termux](https://f-droid.org/packages/com.termux/). It notices on its own that it's running there.

Setup (about 2 minutes, one time):

1. Install **Termux** and **Termux:API** from [F-Droid](https://f-droid.org/packages/com.termux/) (not the Play Store — those builds are outdated and broken for this).
2. In Termux:
   ```bash
   pkg update && pkg install termux-api jq -y
   ```
3. Grant the Termux:API app **Phone** and **Location** permissions when Android asks (Android requires location access for cell tower info, even though we only read signal strength — this is an Android privacy rule, not something this script needs your location for).
4. Grab and run the script:
   ```bash
   curl -O https://raw.githubusercontent.com/ajtazer/adb-5g-signal-finder/main/signal-finder.sh
   bash signal-finder.sh
   ```

Same live score, same colors, same best-5G/best-4G tracking — just running directly on the phone in your pocket instead of over adb to a laptop. If it shows no data, run `termux-telephony-cellinfo` on its own first to confirm Termux:API is working.

Android tells an app less than it tells adb, so three things differ here:

- There is no SINR on 4G, so 4G is scored on RSRQ instead.
- There is no way to tell a 5G cell you're using next to 4G from one that's only in range, so that case is labelled `5G NSA (4G anchor) or nearby 5G`.
- `SIM=2` doesn't work, because cells aren't listed per SIM.

This project intentionally stays a shell script rather than a compiled Android app — it needs zero build toolchain, so anyone can read, tweak, or fork it in a text editor. A "real" installable APK with a proper home-screen icon would need Android Studio + Gradle + a signing key and isn't in this repo yet — open an issue or PR if that's wanted.

## What the numbers mean

```
Signal Finder  —  21:03:21
made by Tazer @ Pahaad
========================================

  SIGNAL:  67/100  GOOD         [5G NR]
  [################........]

  Trend: ▲ getting better

  raw: RSRP -89 dBm | quality -9 dB | SINR/SNR 18 dB
  cell: PCI 426, band n78

  Best 5G NR : 64/100 at 21:03:21 (PCI 426)
  Best 4G LTE: not seen yet

  m = mark this spot, Ctrl+C = stop
```

Real runs, not mockups — one weak 5G spot, one strong 4G fallback spot:

<p>
  <img src="images/weak-5g-example.jpg" width="420" alt="Real terminal output showing a weak 5G NR reading" />
  <img src="images/strong-4g-example.jpg" width="420" alt="Real terminal output showing a strong 4G LTE fallback reading" />
</p>

The **SIGNAL score (0-100)** is the only thing you really need to watch — higher is better, and the trend arrow tells you if your last step helped. Everything else is there for people who want the raw detail:

Everything comes from `dumpsys telephony.registry`, filtered **on the phone itself** (not pulled in full over the wire) for a few lines per SIM: `mSignalStrength=` (the numbers below), `mCellIdentity=` (which cell) and `mDataConnectionState=` (which SIM your mobile data is on).

- **RSRP** (Reference Signal Received Power) — raw signal strength in dBm. Closer to 0 = stronger.
- **RSRQ** (Reference Signal Received Quality) — how clean the signal is relative to noise/interference.
- **SINR / RS-SNR** — signal-to-interference-plus-noise ratio. This is the number that best predicts actual throughput.
- **PCI** (Physical Cell ID) + band — which specific cell/tower you're camped on, so you can tell when you've walked far enough to hand off to a different cell.

These combine into the single 0–100 score (60% weight on RSRP, 40% on SINR) with a label: EXCELLENT / GOOD / FAIR / WEAK / VERY WEAK. If a phone doesn't report SINR, RSRQ takes its place and the screen says so.

The script also detects whether your *primary* connection is actually 5G NR or has silently fallen back to 4G LTE at that exact moment (this happens more than the status bar lets on) and labels it honestly instead of showing a blank/wrong reading. "Best 5G NR" and "Best 4G LTE" are tracked separately for this reason — a strong LTE reading won't bury a genuinely good 5G spot. Both use the average of 3 readings, so one lucky sample doesn't count.

Some carriers run 5G on top of a 4G connection (non-standalone, NSA). That shows up as `5G NSA (4G anchor)`, scored on the 5G part. The 5G part usually only exists while data is flowing, so keep something downloading while you walk.

## Notes / limitations

- Needs Android 10 or newer; older versions print the signal in a different format. No special permission needed.
- The 0-100 scoring thresholds are tuned against real NR/LTE ranges but are a heuristic, not a spec — treat it as "higher is better," not a certified measurement.
- Wireless ADB over your phone's own hotspot has a practical range limit (same as any Wi-Fi hotspot, ~10-15m indoors) — the ADB link will usually drop before the actual cellular signal does.
- This tool only *reads* signal data. It doesn't change any network settings on your device.
- `./test.sh` runs the script on made-up readings, no phone needed.
- The December 2026 rewrite (one script for both modes, dual SIM, NSA 5G, marking spots) has only been tested that way, not on a real phone. The terminal screenshots above are from the version before it.

## License

MIT

## The story behind this

I was working from home from my village on a hill station, during monsoon season, on a realme phone with a Jio True5G SIM. 5G kept flickering in and out depending on which corner of the house I was standing in, and there was no good way to tell *where* it was actually strongest — the status bar icon just shows a "5G" glyph with barely any resolution, and it lies to you constantly (shows 5G even when you're technically on LTE with NSA anchoring).

<img src="images/wfh-setup.jpg" width="450" alt="Actual WFH setup — laptop on lap, phone mounted on a tripod for the video call, running the first version of this script" />

*Last night — found out this exact spot had the best 5G connectivity in the area.*

It started as a much bigger idea: force the phone into **NR-only mode** so it would never silently fall back to 4G. We went pretty deep down that path with Claude — reading build props, decoding the phone's actual `TelephonyManager` allowed-network-types bitmask (turned out to be `916479`, which decodes bit-for-bit against AOSP's `1<<(type-1)` RAT constants), poking at `cmd phone set-allowed-network-types-for-users`, watching `logcat` for the internal validation errors. Every attempt to force NR-only either got rejected by the OEM's custom validation (`"user set wrong networkTypes!"`) or failed silently — Realme/Oppo's telephony stack has its own guardrails on top of stock Android that don't line up cleanly with the public API, at least on this build. Nothing was ever actually changed on the device; every experiment was read-only or a verified no-op.

So we changed the goal: instead of *forcing* 5G, just help me *find* it. That's a much simpler, much safer problem — read live signal strength over `adb`, do it fast enough to walk around with, and make the numbers make sense without needing a radio engineering background.

What came out of that:
- Realized the phone's own `dumpsys telephony.registry` exposes `RSRP`/`RSRQ`/`SINR` per active cell, live, no permissions drama since `adb shell` already has read access
- First draft was slow (pulling the whole multi-KB telephony dump every second over the phone's own hotspot) and had broken ANSI colors (a classic bash gotcha — `RED='\033[0;31m'` in single quotes is literal text, not an escape byte)
- Fixed both, then simplified 3 separate dB meters into one 0–100 score with a plain-English label, because nobody standing in a doorway in the rain wants to mentally convert dBm into "is this good"
- Added a smoothed trend arrow (▲/▼) so you know if your last step actually helped, without needing to read raw numbers at all
- Split "best spot" tracking into 5G vs 4G separately, since a strong LTE reading was burying genuinely good 5G spots in the same "best" slot

End result: point your laptop at your phone over `adb`, walk around, watch the score climb.
