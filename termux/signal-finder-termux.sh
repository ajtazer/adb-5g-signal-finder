#!/data/data/com.termux/files/usr/bin/bash
# There is one script now: ../signal-finder.sh notices by itself when it runs in Termux.
# This file stays so that old commands and download links still lead somewhere.
main="$(dirname "$0")/../signal-finder.sh"
[ -f "$main" ] && exec bash "$main" "$@"

echo "Signal Finder is one script for laptop and Termux now. Get it with:"
echo "  curl -O https://raw.githubusercontent.com/ajtazer/adb-5g-signal-finder/main/signal-finder.sh"
echo "  bash signal-finder.sh"
exit 1
