#!/data/data/com.termux/files/usr/bin/bash
# 5G Signal Finder — Termux edition. Runs entirely ON the phone, no laptop/adb needed.
#
# Setup (one-time, ~2 minutes):
#   1. Install "Termux" and "Termux:API" from F-Droid (NOT Play Store — those builds are outdated/broken)
#      https://f-droid.org/packages/com.termux/
#      https://f-droid.org/packages/com.termux.api/
#   2. Open Termux and run:
#        pkg update && pkg install termux-api jq -y
#        termux-setup-storage
#   3. Grant Termux:API app the "Phone" and "Location" permissions when Android asks
#      (location is required by Android for cell tower info, even though we only read signal strength)
#   4. Run this script: bash signal-finder-termux.sh
#
# If it shows no data, run `termux-telephony-cellinfo` by itself first to confirm
# Termux:API is working and see the raw JSON — field names can vary slightly by
# Android/Termux:API version, which is why this script searches for keys generically
# (anything containing "rsrp", "rsrq", "sinr"/"snr") instead of hardcoding exact names.

RED=$'\033[0;31m'
YELLOW=$'\033[0;33m'
GREEN=$'\033[0;32m'
BOLD=$'\033[1m'
DIM=$'\033[2m'
RESET=$'\033[0m'

command -v termux-telephony-cellinfo >/dev/null 2>&1 || {
  echo "termux-telephony-cellinfo not found."
  echo "Run: pkg install termux-api"
  echo "And make sure the Termux:API app (from F-Droid) is installed too."
  exit 1
}
command -v jq >/dev/null 2>&1 || {
  echo "jq not found. Run: pkg install jq"
  exit 1
}

best_5g_score=-1
best_5g_time=""
best_4g_score=-1
best_4g_time=""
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
  json=$(termux-telephony-cellinfo 2>/dev/null)

  clear
  echo -e "${BOLD}Signal Finder (Termux)${RESET}  —  $(date +%T)"
  echo -e "${DIM}made by Tazer @ Pahaad${RESET}"
  echo "========================================"
  echo ""

  if [ -z "$json" ] || [ "$json" = "[]" ]; then
    echo -e "${RED}No cell data — check Termux:API permissions (Phone + Location)${RESET}"
    sleep 1
    continue
  fi

  # find the registered cell (prefer nr, fall back to lte) — search generically
  # since exact key casing/naming can differ across Termux:API versions
  cell=$(echo "$json" | jq -c '[.[] | select(.registered==true)] | (map(select(.type=="nr")) + map(select(.type=="lte")) + .)[0] // empty')

  if [ -z "$cell" ] || [ "$cell" = "null" ]; then
    echo -e "${RED}No registered cell found right now${RESET}"
    sleep 1
    continue
  fi

  rat_type=$(echo "$cell" | jq -r '.type // "unknown"')
  rsrp=$(echo "$cell" | jq -r 'to_entries[] | select(.key|test("rsrp";"i")) | .value' | head -1)
  sinr=$(echo "$cell" | jq -r 'to_entries[] | select(.key|test("sinr|snr";"i")) | .value' | head -1)
  pci=$(echo "$cell" | jq -r '.pci // .cid // "?"')

  if [ -z "$rsrp" ] || [ "$rsrp" = "null" ] || [ -z "$sinr" ] || [ "$sinr" = "null" ]; then
    echo -e "${RED}Cell found but no usable signal numbers yet — try: termux-telephony-cellinfo${RESET}"
    sleep 1
    continue
  fi

  if [ "$rat_type" = "nr" ]; then
    is_5g=1
    rat="5G NR"
  else
    is_5g=0
    rat="4G LTE (no active 5G here)"
  fi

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

  if [ "$is_5g" = "1" ]; then
    if [ $score -gt $best_5g_score ]; then best_5g_score=$score; best_5g_time=$(date +%T); fi
  else
    if [ $score -gt $best_4g_score ]; then best_4g_score=$score; best_4g_time=$(date +%T); fi
  fi

  printf "  %sSIGNAL: %3d/100  %-10s${RESET}   [%s]\n" "$color" "$score" "$label" "$rat"
  printf "  %s%s${RESET}\n" "$color" "$(bar $score)"
  echo ""
  [ -n "$trend" ] && echo -e "  Trend: $trend"
  echo ""
  echo -e "  ${DIM}raw: RSRP ${rsrp} dBm | SINR/SNR ${sinr} dB | PCI ${pci}${RESET}"
  echo ""
  if [ $best_5g_score -ge 0 ]; then
    echo -e "  ${BOLD}Best 5G NR : ${best_5g_score}/100 at ${best_5g_time}${RESET}"
  else
    echo -e "  ${DIM}Best 5G NR : not seen yet${RESET}"
  fi
  if [ $best_4g_score -ge 0 ]; then
    echo -e "  ${DIM}Best 4G LTE: ${best_4g_score}/100 at ${best_4g_time}${RESET}"
  else
    echo -e "  ${DIM}Best 4G LTE: not seen yet${RESET}"
  fi
  echo ""
  echo -e "  ${DIM}Ctrl+C to stop.${RESET}"

  sleep 1
done
