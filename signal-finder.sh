#!/bin/bash
# 5G/4G Signal Finder — live signal strength over ADB, no root needed.
# Walk around with the phone; watch this terminal on your laptop.
#
# Usage:
#   ./signal-finder.sh              # uses the sole connected adb device
#   ./signal-finder.sh <serial>     # e.g. ./signal-finder.sh 10.213.86.249:5555
#   ADB_DEVICE=<serial> ./signal-finder.sh

DEVICE="${1:-$ADB_DEVICE}"
if [ -n "$DEVICE" ]; then
  ADB_TARGET=(-s "$DEVICE")
else
  ADB_TARGET=()
fi

# Real escape bytes (ANSI-C quoting) - plain '\033' in single quotes is NOT
# an escape byte, it's literal text, and won't render through printf %s.
RED=$'\033[0;31m'
YELLOW=$'\033[0;33m'
GREEN=$'\033[0;32m'
BOLD=$'\033[1m'
DIM=$'\033[2m'
RESET=$'\033[0m'

best_5g_score=-1
best_5g_time=""
best_5g_pci=""
best_4g_score=-1
best_4g_time=""
best_4g_pci=""
prev_pci=""
last_5g_seen=""
history=()
prev_avg=""

bar() {
  local pct=$1 width=24
  [ "$pct" -lt 0 ] && pct=0
  [ "$pct" -gt 100 ] && pct=100
  local filled=$(( pct * width / 100 ))
  local empty=$(( width - filled ))
  printf "["
  [ $filled -gt 0 ] && printf "%0.s#" $(seq 1 $filled)
  [ $empty -gt 0 ] && printf "%0.s." $(seq 1 $empty)
  printf "]"
}

while true; do
  # One adb round-trip: dumpsys is run once remotely, filtered twice server-side,
  # so only ~2 short lines cross the link instead of the whole (huge) dump.
  # anchored to line-start so this only matches the real top-level serving-cell
  # identity, not the nested mBarringInfo={mCellIdentity=...} line a few lines below it
  raw=$(adb "${ADB_TARGET[@]}" shell 'D=$(dumpsys telephony.registry 2>/dev/null); echo "$D" | grep -m1 "mSignalStrength="; echo "$D" | grep -m1 -E "^ *mCellIdentity=CellIdentity(Nr|Lte)"' 2>/dev/null)

  ss_line=$(echo "$raw" | grep "mSignalStrength=")
  ci_line=$(echo "$raw" | grep "mCellIdentity=")

  primary=$(echo "$ss_line" | grep -oE "primary=CellSignalStrength[A-Za-z]+")

  clear
  echo -e "${BOLD}Signal Finder${RESET}  —  $(date +%T)"
  echo -e "${DIM}made by Tazer @ Pahaad${RESET}"
  echo "========================================"
  echo ""

  if [ -z "$ss_line" ]; then
    echo -e "${RED}No data — check the adb connection${RESET}"
    echo -e "${DIM}(try: adb devices, or pass a serial: ./signal-finder.sh <serial>)${RESET}"
    sleep 1
    continue
  fi

  if [[ "$primary" == *Nr ]]; then
    is_5g=1
    rat="5G NR"
    rsrp=$(echo "$ss_line" | grep -oE "ssRsrp = -?[0-9]+" | grep -oE -- "-?[0-9]+$")
    sinr=$(echo "$ss_line" | grep -oE "ssSinr = -?[0-9]+" | grep -oE -- "-?[0-9]+$")
    qual=$(echo "$ss_line" | grep -oE "ssRsrq = -?[0-9]+" | grep -oE -- "-?[0-9]+$")
  else
    is_5g=0
    rat="4G LTE (no active 5G here)"
    rsrp=$(echo "$ss_line" | grep -oE "[^i]rsrp=-?[0-9]+" | grep -oE -- "-?[0-9]+$")
    sinr=$(echo "$ss_line" | grep -oE "rssnr=-?[0-9]+" | grep -oE -- "-?[0-9]+$")
    qual=$(echo "$ss_line" | grep -oE "[^s]rsrq=-?[0-9]+" | grep -oE -- "-?[0-9]+$")
  fi

  pci=$(echo "$ci_line" | grep -oE "mPci ?= ?[0-9]+" | grep -oE "[0-9]+$")
  band=$(echo "$ci_line" | grep -oE "mBands ?= ?\[[0-9]+\]" | grep -oE "[0-9]+")
  # 2147483647 is Android's "unavailable" sentinel for int fields - never show it as a real value
  [ "$pci" = "2147483647" ] && pci="?"
  [ -z "$band" ] && band="?"

  if [ -z "$rsrp" ] || [ "$rsrp" = "2147483647" ] || [ -z "$sinr" ] || [ "$sinr" = "2147483647" ]; then
    echo -e "${RED}No usable signal reading right now (between measurements)${RESET}"
    sleep 1
    continue
  fi

  # --- composite 0-100 score: 60% strength (RSRP), 40% quality (SINR) ---
  score_rsrp=$(( (rsrp + 120) * 100 / 60 ))
  score_sinr=$(( (sinr + 5) * 100 / 25 ))
  [ $score_rsrp -lt 0 ] && score_rsrp=0; [ $score_rsrp -gt 100 ] && score_rsrp=100
  [ $score_sinr -lt 0 ] && score_sinr=0; [ $score_sinr -gt 100 ] && score_sinr=100
  score=$(( (score_rsrp * 60 + score_sinr * 40) / 100 ))

  if [ $score -ge 80 ]; then label="EXCELLENT"; color=$GREEN
  elif [ $score -ge 60 ]; then label="GOOD"; color=$GREEN
  elif [ $score -ge 40 ]; then label="FAIR"; color=$YELLOW
  elif [ $score -ge 20 ]; then label="WEAK"; color=$RED
  else label="VERY WEAK"; color=$RED
  fi

  # smooth over the last 3 readings so single-sample jitter doesn't flip the trend arrow
  history+=("$score")
  while [ ${#history[@]} -gt 3 ]; do history=("${history[@]:1}"); done
  sum=0
  for h in "${history[@]}"; do sum=$(( sum + h )); done
  avg=$(( sum / ${#history[@]} ))

  trend=""
  if [ -n "$prev_avg" ]; then
    diff=$(( avg - prev_avg ))
    if [ $diff -gt 2 ]; then trend="${GREEN}▲ getting better${RESET}"
    elif [ $diff -lt -2 ]; then trend="${RED}▼ getting worse${RESET}"
    else trend="${DIM}— steady${RESET}"
    fi
  fi
  prev_avg=$avg

  cell_change=""
  if [ -n "$prev_pci" ] && [ "$pci" != "$prev_pci" ]; then
    cell_change="  ${YELLOW}<<< switched tower/cell >>>${RESET}"
  fi
  prev_pci=$pci

  if [ "$is_5g" = "1" ]; then
    last_5g_seen=$(date +%T)
    if [ $score -gt $best_5g_score ]; then
      best_5g_score=$score
      best_5g_time=$(date +%T)
      best_5g_pci=$pci
    fi
  else
    if [ $score -gt $best_4g_score ]; then
      best_4g_score=$score
      best_4g_time=$(date +%T)
      best_4g_pci=$pci
    fi
  fi

  printf "  %sSIGNAL: %3d/100  %-10s${RESET}   [%s]\n" "$color" "$score" "$label" "$rat"
  printf "  %s%s${RESET}\n" "$color" "$(bar $score)"
  echo ""
  [ -n "$trend" ] && echo -e "  Trend: $trend"
  echo ""
  echo -e "  ${DIM}raw: RSRP ${rsrp} dBm | quality ${qual} dB | SINR/SNR ${sinr} dB${RESET}"
  echo -e "  ${DIM}cell: PCI ${pci}, band n${band}${RESET}${cell_change}"
  if [ "$is_5g" = "0" ] && [ -n "$last_5g_seen" ]; then
    echo -e "  ${DIM}(last saw 5G NR at ${last_5g_seen})${RESET}"
  fi
  echo ""
  if [ $best_5g_score -ge 0 ]; then
    echo -e "  ${BOLD}Best 5G NR : ${best_5g_score}/100 at ${best_5g_time} (PCI ${best_5g_pci})${RESET}"
  else
    echo -e "  ${DIM}Best 5G NR : not seen yet${RESET}"
  fi
  if [ $best_4g_score -ge 0 ]; then
    echo -e "  ${DIM}Best 4G LTE: ${best_4g_score}/100 at ${best_4g_time} (PCI ${best_4g_pci})${RESET}"
  else
    echo -e "  ${DIM}Best 4G LTE: not seen yet${RESET}"
  fi
  echo ""
  echo -e "  ${DIM}Ctrl+C to stop.${RESET}"

  sleep 1
done
