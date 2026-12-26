#!/bin/bash
# Runs signal-finder.sh on made-up readings through a fake adb and a fake Termux:API, no phone needed: ./test.sh
# The readings copy the format Android prints (AOSP, Android 10 to 16).
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d)
export T
trap 'rm -rf "$T"' EXIT
U=2147483647   # Android's "unavailable"
readings=0
fails=0

fake() { printf '#!/bin/bash\n%s\n' "$2" > "$T/$1"; chmod +x "$T/$1"; }
# Each call uses up one reading. When none are left, the 1 s pause between readings ends the script instead.
next='read -r n < "$T/next"; echo $((n + 1)) > "$T/next"; r=$(<"$T/reading.$n")
case $r in adb:*) echo "$r" >&2 ;; *) echo "$r" ;; esac'
echo 1 > "$T/next"
fake dumpsys "$next"
fake adb 'for cmd; do :; done; sh -c "$cmd"'   # the last argument is what the phone would run
fake termux-telephony-cellinfo "echo 'WARNING: linker: harmless noise' >&2; $next"
fake sleep '[ "$1" = 1 ] || exit 0; read -r n < "$T/next"; [ -e "$T/reading.$n" ] || kill $PPID'
fake clear ''

add() { readings=$((readings + 1)); printf '%s\n' "$1" > "$T/reading.$readings"; }

# sim <slot> <data state> <registered on: Nr, Lte, null> <4G "rsrp rsrq snr"> <5G "rsrp rsrq sinr">
sim() {
  local slot=$1 data=$2 on=$3 primary=Lte
  set -- ${4:-$U $U $U} ${5:-$U $U $U}
  [ $1 = $U ] && [ $4 != $U ] && primary=Nr
  echo "  Phone Id=$slot"
  echo "    mSignalStrength=SignalStrength:{mGsm=CellSignalStrengthGsm: rssi=$U ber=$U mTa=$U mLevel=0,mLte=CellSignalStrengthLte: rssi=$U rsrp=$1 rsrq=$2 rssnr=$3 cqi=$U ta=$U level=0 parametersUseForLevel=0,mNr=CellSignalStrengthNr:{ csiRsrp = $U csiRsrq = $U csiSinr = $U ssRsrp = $4 ssRsrq = $5 ssSinr = $6 level = 0 parametersUseForLevel = 0 },primary=CellSignalStrength$primary}"
  echo "    mDataConnectionState=$data"
  case $on in
    Nr)  echo "    mCellIdentity=CellIdentityNr:{ mPci = 426 mTac = 1 mNrArfcn = 635334 mBands = [78] }" ;;
    Lte) echo "    mCellIdentity=CellIdentityLte:{ mCi=1 mPci=101 mTac=1 mEarfcn=1300 mBands=[3] }" ;;
    *)   echo "    mCellIdentity=null" ;;
  esac
  echo "    mBarringInfo=BarringInfo {mCellIdentity=CellIdentityLte:{ mCi=$U mPci=$U mBands=[] }}"
}

# check <name> <VAR=value or ""> <text the last screen must show>...
check() {
  local name=$1 var=$2 out want
  shift 2
  out=$(env $var PATH="$T:$PATH" HOME="$T" /bin/bash "$here/signal-finder.sh" </dev/null 2>&1 | sed $'s/\033\\[[0-9;]*m//g')
  out=${out##*Signal Finder}
  for want; do
    if [[ "$out" != *"$want"* ]]; then
      echo "FAIL  $name: expected \"$want\", got:$out"
      fails=$((fails + 1))
      return
    fi
  done
  echo "ok    $name"
}

add "$(sim 0 2 Nr "" "-89 -11 18")"
check "standalone 5G" "" "67/100" "[5G NR]" "PCI 426, band n78"
add "$(sim 0 2 Lte "-95 -11 9" "-88 -10 21")"
check "5G on a 4G anchor (NSA)" "" "71/100" "[5G NSA (4G anchor)]" "4G anchor PCI 101, band 3"
add "$(sim 0 2 Lte "-95 -11 9" "-88 -10 21")"
add "$(sim 0 2 Lte "-95 -11 9")"
check "losing the 5G part is not a tower switch" "" $'cell: PCI 101, band 3\n'
add "$(sim 0 2 Lte "-84 -8 13")"
check "4G only" "" "64/100" "[4G LTE (no active 5G here)]"
add "$(sim 0 2 Lte "-84 -8 $U")"
check "phone without SINR: scored on RSRQ" "" "68/100" "no SINR reported"
old=$(sim 0 2 Lte "-105 -14 10")
add "${old//parametersUseForLevel/x}"
check "Android 10: SNR comes in tenths of a dB" "" "24/100" "SNR 1 dB"

two="$(sim 0 0 Lte "-112 -15 -2")
$(sim 1 2 Nr "" "-80 -10 22")"
add "$two"
check "reads the SIM with mobile data" "" "79/100" "on SIM 2"
add "$two"
check "SIM=1 overrides that" "SIM=1" "12/100" "on SIM 1"
add "$two"
add "$(sim 0 0 Lte "-84 -8 13"; sim 1 0 null)"
check "data SIM out of service: not the other SIM's score" "" "No 4G/5G signal"

add "$(sim 0 0 null)"
check "no service or airplane mode" "" "No 4G/5G signal: airplane mode"
add "adb: more than one device/emulator"
check "adb's own error is shown" "" "adb: more than one device/emulator"

for i in 0 1 2 3 4 5 6 7 8 9; do add "$(sim 0 2 Nr "" "$((i * 2 - 100)) -11 5")"; done
check "slow climb: arrow up" "" "getting better"
for i in 1 2 3 4 5 6 7 8 9 10; do add "$(sim 0 2 Lte "-75 -7 14")"; done
add "$(sim 0 2 Nr "" "-98 -12 6")"
check "4G to 5G starts the trend over" "" "measuring (1/10)"
for r in "-100 -12 5" "-100 -12 5" "-80 -10 22" "-100 -12 5"; do add "$(sim 0 2 Nr "" "$r")"; done
check "one lucky sample is not the best spot" "" "Best 5G NR : 49/100"

if command -v jq >/dev/null; then
  termux=PREFIX=/data/data/com.termux/files/usr
  add '[{"type":"lte","registered":true,"dbm":-84,"pci":101,"rsrp":-84,"rsrq":-8,"bands":[40]}]'
  check "Termux on 4G (it never reports SINR)" $termux "68/100" "[4G LTE" "band 40"
  add '[{"type":"lte","registered":true,"dbm":-84,"pci":101}]'
  check "Termux:API before v0.51 (only dbm)" $termux "60/100" "scored on strength alone"
  add '[{"type":"lte","registered":true,"rsrp":-95,"rsrq":-11,"pci":101},{"type":"nr","registered":false,"ss_rsrp":-88,"ss_rsrq":-10,"ss_sinr":21,"pci":426,"bands":[78]}]'
  check "Termux with 5G beside 4G" $termux "71/100" "[5G NSA (4G anchor)" "PCI 426, band n78"
  add '{"error":"Please grant the following permission to use this command: android.permission.ACCESS_FINE_LOCATION"}'
  check "Termux without permission" $termux "Please grant the following permission"
else
  echo "skip  Termux checks: jq is not installed"
fi

[ $fails -eq 0 ] && echo "all good" || { echo "$fails failed"; exit 1; }
