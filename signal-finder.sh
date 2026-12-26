#!/bin/bash
# 5G/4G Signal Finder — live signal strength, no root needed.
# On a laptop it reads the phone over ADB: walk around with the phone, watch this terminal.
# In Termux on the phone itself it reads Termux:API instead: no laptop, no adb.
#
# Usage:
#   ./signal-finder.sh              # uses the sole connected adb device (in Termux: this phone)
#   ./signal-finder.sh <serial>     # e.g. ./signal-finder.sh 10.213.86.249:5555
#   ADB_DEVICE=<serial> ./signal-finder.sh
#   SIM=2 ./signal-finder.sh        # SIM slot 2 instead of the SIM carrying mobile data (adb only)
#   SAY=1 ./signal-finder.sh        # also speak the score when it moves
#
# While it runs: m marks the spot you are standing in, Ctrl+C stops and ranks the marked spots.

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

CSV="$HOME/signal-spots.csv"
NO_SIGNAL="No 4G/5G signal: airplane mode, no service, no SIM, or on 2G/3G"

best_5g_score=-1
best_5g_time=""
best_5g_cell=""
best_4g_score=-1
best_4g_time=""
best_4g_cell=""
prev_pci=""
prev_net=""
last_5g_seen=""
history=()
spots=()
spoken=-100   # last score spoken; -100 = nothing yet, so the next one always is

need() {
  command -v "$1" >/dev/null 2>&1 || { echo "$1 not found. $2"; exit 1; }
}

case "$SIM" in
  ""|[1-9]) sim=${SIM:+$((SIM - 1))} ;;   # slot being read, counted from 0; empty = not picked yet
  *) echo "SIM is a slot number, e.g. SIM=2"; exit 1 ;;
esac

if [ -z "$DEVICE" ] && [[ "$PREFIX" == *com.termux* ]]; then
  reader=read_termux
  tts=termux-tts-speak
  need termux-telephony-cellinfo "Run: pkg install termux-api (and install the Termux:API app from F-Droid)"
  need jq "Run: pkg install jq"
  [ -n "$SIM" ] && { echo "SIM= only works over adb: Termux:API doesn't say which SIM a cell belongs to."; exit 1; }
else
  reader=read_adb
  tts=say
  need adb "On macOS: brew install android-platform-tools"
fi
[ -n "$SAY" ] && need "$tts" "SAY=1 speaks through it (say on macOS, termux-tts-speak in Termux)."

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

# num <key> <text>: the number after <key>, or nothing if there is none.
# 2147483647 is Android's "unavailable" sentinel for int fields - never treat it as a real value.
num() {
  local re="$1(-?[0-9]+)"
  [[ $2 =~ $re ]] && [ "${BASH_REMATCH[1]}" != 2147483647 ] && echo "${BASH_REMATCH[1]}"
}

# Run a command but give up after ~4 s, so a dropped link can't leave the last score on screen as if live.
# No stdin: adb and termux-api both read it, and would swallow the m key.
# set -m gives the command its own process group. termux-telephony-cellinfo is only a wrapper, and killing
# just the wrapper would leave the stuck half behind, still holding our output open.
limit() {
  local pid end=$((SECONDS + 5))   # SECONDS counts whole seconds, so this is 4 to 5
  set -m
  "$@" </dev/null &
  pid=$!
  set +m
  trap "kill -- -$pid 2>/dev/null; exit" INT
  while kill -0 $pid 2>/dev/null; do
    if [ $SECONDS -ge $end ]; then
      kill -- -$pid 2>/dev/null
      wait $pid 2>/dev/null
      echo "No answer from the phone for 4 seconds"
      return
    fi
    sleep 0.1
  done
}

# Both readers fill in: rsrp sinr rsrq is_5g rat pci band anchor. No rsrp means no reading: why (and hint) say so.

read_adb() {
  local out line sig id lte re k=0 phones=0 sigs=() ids=()
  # dumpsys is filtered on the phone, so only a few lines per SIM cross the link instead of the whole (huge) dump.
  # anchored to line-start so this only matches the real top-level serving-cell
  # identity, not the nested mBarringInfo={mCellIdentity=...} line a few lines below it
  out=$(limit adb "${ADB_TARGET[@]}" shell -n \
    'dumpsys telephony.registry | grep -E "^ *(Phone Id|mSignalStrength|mDataConnectionState|mCellIdentity)="' 2>&1)
  while IFS= read -r line; do
    case "$line" in
      *"Phone Id="*)            k=$((phones++)) ;;
      *mSignalStrength=*)       sigs[k]=$line ;;
      *mDataConnectionState=2*) [ -z "$SIM" ] && sim=$k ;;   # 2 = connected
      *mCellIdentity=*)         ids[k]=$line ;;
    esac
  done <<< "$out"

  # No SIM carries mobile data (on Wi-Fi, say): take the first one with a signal.
  # Either way stay on it, so losing service reads as no signal and not as the other SIM's score.
  if [ -z "$sim" ]; then
    for k in "${!sigs[@]}"; do
      case "${sigs[k]}" in *"ssRsrp = -"*|*" rsrp=-"*) sim=$k; break ;; esac
    done
  fi
  sig=${sigs[sim]}
  id=${ids[sim]}

  if [ ${#sigs[@]} -eq 0 ]; then
    why=${out:-The phone answered, but with no signal data}
    hint="(more than one phone: ./signal-finder.sh <serial>, as listed by adb devices -l)
(wireless and out of range: adb connect <phone-ip>:5555)"
  elif [ -z "$sig" ]; then
    why="This phone has no SIM slot $((sim + 1))"
  elif [[ "$sig" == *"=SignalStrength: "* ]]; then
    why="This phone's Android is too old for this script (it needs Android 10 or newer)"
  else
    why=$NO_SIGNAL
  fi

  rsrp=$(num 'ssRsrp = ' "$sig")
  lte=$(num ' rsrp=' "$sig")
  if [ -n "$rsrp" ]; then
    is_5g=1
    rat="5G NR"
    sinr=$(num 'ssSinr = ' "$sig")
    rsrq=$(num 'ssRsrq = ' "$sig")
    # 4G alive too, and that is where the phone is registered: 5G added on top of a 4G anchor (non-standalone)
    if [ -n "$lte" ] && [[ "$id" != *CellIdentityNr* ]]; then
      rat="5G NSA (4G anchor)"
      anchor="4G anchor "
    fi
  else
    rsrp=$lte
    sinr=$(num 'rssnr=' "$sig")
    rsrq=$(num ' rsrq=' "$sig")
    # Android 10 reports LTE SNR in tenths of a dB; parametersUseForLevel= came with Android 11, which uses dB
    [ -n "$sinr" ] && [[ "$sig" != *parametersUseForLevel=* ]] && sinr=$((sinr / 10))
  fi
  [ ${#sigs[@]} -gt 1 ] && rat="$rat on SIM $((sim + 1))"

  pci=$(num 'mPci ?= ?' "$id")
  re='mBands ?= ?\[([0-9, ]+)\]'
  [[ "$id" =~ $re ]] && band=${BASH_REMATCH[1]}
  [[ "$id" == *CellIdentityNr* ]] && band=${band:+n${band//, /, n}}
}

# Which cell to score: a registered 5G one, else (on 4G) the strongest 5G one listed, else the registered 4G one.
# dbm is the same number as RSRP here, and all that Termux:API before v0.51 gives.
PICK_CELL='
  def rsrp: .ss_rsrp // .rsrp // .dbm | select(type == "number" and . < 0);
  if type == "object" then "|||||||\(.error)" else
    map(select((.type == "nr" or .type == "lte") and rsrp))
    | select(any(.registered))
    | [ (.[] | select(.type == "nr" and .registered)),
        (map(select(.type == "nr")) | max_by(rsrp) | values),
        (.[] | select(.registered)) ][0]
    | "\(.type)|\(.registered)|\(rsrp)|\(.ss_sinr // "")|\(.ss_rsrq // .rsrq // "")|\(.pci // "")|\(.bands // [] | map(tostring) | join(", "))|"
  end'

read_termux() {
  local json picked type registered
  json=$(limit termux-telephony-cellinfo 2>/dev/null)
  picked=$(printf '%s' "$json" | jq -r "$PICK_CELL" 2>/dev/null) || why=$json   # not JSON: an error message
  [ -n "$picked" ] && IFS='|' read -r type registered rsrp sinr rsrq pci band why <<< "$picked"
  why=${why:-$NO_SIGNAL}
  hint="(check the Termux:API app: installed from F-Droid, Phone + Location allowed, Location switched on)"
  if [ "$type" = "nr" ]; then
    is_5g=1
    rat="5G NR"
    band=${band:+n${band//, /, n}}
    # Termux:API doesn't say whether this is the phone's own 5G leg or a 5G cell it merely hears
    [ "$registered" = "true" ] || rat="5G NSA (4G anchor) or nearby 5G"
  fi
}

# Speak in the background. Skipped while still talking: the next reading is fresher anyway.
speak() {
  kill -0 "$say_pid" 2>/dev/null && return 1
  "$tts" "$1" </dev/null >/dev/null 2>&1 &
  say_pid=$!
}

# Saved right away, so a closed terminal or a killed Termux loses nothing.
mark_spot() {
  local name
  printf '\n  Name this spot: '
  read -r name
  name=${name//[,\"]/ }
  name=${name:-spot $(( ${#spots[@]} + 1 ))}
  spots+=("$smooth,$rat,$name")
  [ -s "$CSV" ] || echo "time,spot,score,network" > "$CSV"
  echo "$(date '+%F %T'),$name,$smooth,$rat" >> "$CSV" || sleep 3   # long enough to read bash's error
}

finish() {
  local score net name i=0
  echo ""
  if [ ${#spots[@]} -gt 0 ]; then
    echo -e "${BOLD}Your spots, best first (5G before 4G):${RESET}"
    printf '%s\n' "${spots[@]}" | sort -t, -k2.1,2.1r -k1,1nr | while IFS=, read -r score net name; do
      printf '  %2d. %3d/100  %s  [%s]\n' $((++i)) "$score" "$name" "$net"
    done
    [ -w "$CSV" ] && echo "Saved in $CSV"
  fi
  exit 0
}
trap finish INT
# Ctrl+C can land inside read -s, and bash then exits without turning the terminal's echo back on
tty_state=$(stty -g 2>/dev/null)
trap '[ -n "$tty_state" ] && stty "$tty_state"' EXIT

while true; do
  is_5g=0 rat="4G LTE (no active 5G here)" rsrp="" sinr="" rsrq="" pci="" band="" anchor="" why="" hint=""
  $reader

  clear
  echo -e "${BOLD}Signal Finder${RESET}  —  $(date +%T)"
  echo -e "${DIM}made by Tazer @ Pahaad${RESET}"
  echo "========================================"
  echo ""

  if [ -z "$rsrp" ]; then
    printf '%s\n' "${RED}${why}${RESET}"
    [ -n "$hint" ] && printf '%s\n' "${DIM}${hint}${RESET}"
    [ -n "$SAY" ] && [ $spoken -ge 0 ] && speak "no signal" && spoken=-100
    sleep 1
    continue
  fi

  # --- composite 0-100 score: 60% strength (RSRP), 40% quality (SINR) ---
  score_rsrp=$(( (rsrp + 120) * 100 / 60 ))
  if [ -n "$sinr" ]; then
    score_sinr=$(( (sinr + 5) * 100 / 25 ))
    sinr_note="SINR/SNR ${sinr} dB"
  elif [ -n "$rsrq" ]; then
    # RSRQ stands in: rougher, but within 7 points of the SINR score on both real screenshots in images/
    score_sinr=$(( (rsrq + 20) * 100 / 15 ))
    sinr_note="no SINR reported, scored on quality instead"
  else
    score_sinr=$score_rsrp
    sinr_note="no SINR or quality reported, scored on strength alone"
  fi
  [ $score_rsrp -lt 0 ] && score_rsrp=0; [ $score_rsrp -gt 100 ] && score_rsrp=100
  [ $score_sinr -lt 0 ] && score_sinr=0; [ $score_sinr -gt 100 ] && score_sinr=100
  score=$(( (score_rsrp * 60 + score_sinr * 40) / 100 ))

  if [ $score -ge 80 ]; then label="EXCELLENT"; color=$GREEN
  elif [ $score -ge 60 ]; then label="GOOD"; color=$GREEN
  elif [ $score -ge 40 ]; then label="FAIR"; color=$YELLOW
  elif [ $score -ge 20 ]; then label="WEAK"; color=$RED
  else label="VERY WEAK"; color=$RED
  fi

  # 4G and 5G scores (or two SIMs') don't compare, so a switch starts the trend over
  if [ "$is_5g$sim" != "$prev_net" ]; then
    history=()
    spoken=-100
  fi
  prev_net="$is_5g$sim"

  history+=("$score")
  [ ${#history[@]} -gt 10 ] && history=("${history[@]:1}")
  n=${#history[@]}

  # smooth over the last 3 readings so one lucky sample can't become the "best" spot
  first=$(( n > 3 ? n - 3 : 0 ))
  sum=0
  for h in "${history[@]:first}"; do sum=$(( sum + h )); done
  smooth=$(( sum / (n - first) ))

  # last 5 readings against the 5 before: slow enough to ignore jitter, long enough to see a slow walk
  trend="${DIM}measuring (${n}/10)${RESET}"
  if [ $n -eq 10 ]; then
    diff=0
    for i in 0 1 2 3 4; do diff=$(( diff + history[i + 5] - history[i] )); done
    diff=$(( diff / 5 ))
    if [ $diff -ge 6 ]; then trend="${GREEN}▲ getting better${RESET}"
    elif [ $diff -le -6 ]; then trend="${RED}▼ getting worse${RESET}"
    else trend="${DIM}— steady${RESET}"
    fi
  fi

  pci=${pci:-?}
  cell="${anchor}PCI ${pci}"
  cell_change=""
  if [ -n "$prev_pci" ] && [ "$pci" != "$prev_pci" ]; then
    cell_change="  ${YELLOW}<<< switched tower/cell >>>${RESET}"
  fi
  prev_pci=$pci

  if [ "$is_5g" = "1" ]; then
    last_5g_seen=$(date +%T)
    if [ $n -ge 3 ] && [ $smooth -gt $best_5g_score ]; then
      best_5g_score=$smooth
      best_5g_time=$(date +%T)
      best_5g_cell=$cell
    fi
  else
    if [ $n -ge 3 ] && [ $smooth -gt $best_4g_score ]; then
      best_4g_score=$smooth
      best_4g_time=$(date +%T)
      best_4g_cell=$cell
    fi
  fi

  printf "  %sSIGNAL: %3d/100  %-10s${RESET}   [%s]\n" "$color" "$score" "$label" "$rat"
  printf "  %s%s${RESET}\n" "$color" "$(bar $score)"
  echo ""
  echo -e "  Trend: $trend"
  echo ""
  echo -e "  ${DIM}raw: RSRP ${rsrp} dBm | quality ${rsrq:-?} dB | ${sinr_note}${RESET}"
  echo -e "  ${DIM}cell: ${cell}, band ${band:-?}${RESET}${cell_change}"
  if [ "$is_5g" = "0" ] && [ -n "$last_5g_seen" ]; then
    echo -e "  ${DIM}(last saw 5G NR at ${last_5g_seen})${RESET}"
  fi
  echo ""
  if [ $best_5g_score -ge 0 ]; then
    echo -e "  ${BOLD}Best 5G NR : ${best_5g_score}/100 at ${best_5g_time} (${best_5g_cell})${RESET}"
  else
    echo -e "  ${DIM}Best 5G NR : not seen yet${RESET}"
  fi
  if [ $best_4g_score -ge 0 ]; then
    echo -e "  ${DIM}Best 4G LTE: ${best_4g_score}/100 at ${best_4g_time} (${best_4g_cell})${RESET}"
  else
    echo -e "  ${DIM}Best 4G LTE: not seen yet${RESET}"
  fi
  echo ""

  # speak the network too: a jump in the score can just mean 5G dropped to 4G
  moved=$(( smooth - spoken ))
  [ -n "$SAY" ] && [ ${moved#-} -ge 5 ] && speak "${rat%% *} $smooth" && spoken=$smooth

  if [ -t 0 ]; then
    echo -e "  ${DIM}m = mark this spot, Ctrl+C = stop${RESET}"
    key=""
    read -rsn1 -t1 key   # also the 1 s pause between readings
    [[ "$key" == [mM] ]] && mark_spot
  else
    echo -e "  ${DIM}Ctrl+C to stop.${RESET}"
    sleep 1
  fi
done
