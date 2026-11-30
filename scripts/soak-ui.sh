#!/bin/zsh
# Overnight Edit-mode soak (spec §18.7): scripted editing in the real app for N hours, every
# save verified byte for byte, with a `leaks` report of the app every 20 minutes.
#   scripts/soak-ui.sh [hours]        (default 8; takes over the screen while it runs)
# Reports go to build/soak/. Leave the Mac alone (and awake: caffeinate is used) meanwhile.
set -euo pipefail
cd "${0:A:h}/.."
HOURS=${1:-8}
MINUTES=$(( HOURS * 60 ))
OUT=build/soak
mkdir -p "$OUT"
xcodegen generate --quiet
xcodebuild -project Proofsheet.xcodeproj -scheme Proofsheet -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData build-for-testing -quiet
echo "▸ Soaking for $HOURS h (until $(date -v+${MINUTES}M '+%H:%M'))"
TEST_RUNNER_PROOFSHEET_UI_SOAK_MINUTES=$MINUTES caffeinate -dimsu xcodebuild -project Proofsheet.xcodeproj -scheme Proofsheet \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData test-without-building \
  -only-testing:ProofsheetUITests/SoakUITests > "$OUT/test.log" 2>&1 &
TEST=$!
SAMPLE=0
while kill -0 $TEST 2>/dev/null; do
  sleep 1200
  APP=$(pgrep -f "DerivedData/Build/Products/Debug/Proofsheet.app/Contents/MacOS/Proofsheet" | head -1 || true)
  [[ -n "$APP" ]] || continue
  SAMPLE=$(( SAMPLE + 1 ))
  leaks "$APP" > "$OUT/leaks-$SAMPLE.txt" 2>&1 || true
  echo "  sample $SAMPLE: $(grep -E 'leaks for' "$OUT/leaks-$SAMPLE.txt" | head -1) · $(ps -o rss= -p "$APP" | awk '{printf "%.0f MB", $1/1024}')"
done
wait $TEST && RESULT=passed || RESULT=failed
echo "▸ Soak $RESULT"
grep -E "UI SOAK|error:|Test Case.*(passed|failed)" "$OUT/test.log" | tail -5
