#!/bin/sh
# Builds the trial, installs it on a simulator and plays one launch; copies the report it wrote into resultats/.
#   Scripts/run.sh <simulator udid> <label> [launch arguments…]      e.g.  Scripts/run.sh $UDID site -ESSAI_RACINE site
#   ESSAI_GARDER=1  keeps the app's data (a relaunch that must find what the previous one stored)
#   ESSAI_ATTENTE   seconds to wait for the end mark (default 120)
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
udid=$1; label=$2; shift 2
app=fr.antor.kanevas.essai
xcodegen=${XCODEGEN:-xcodegen}

cd "$here"
"$xcodegen" generate --quiet
xcodebuild -project EssaiHorsLigne.xcodeproj -scheme EssaiHorsLigne -configuration Debug \
  -destination "platform=iOS Simulator,id=$udid" -derivedDataPath build/derived build -quiet

xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl terminate "$udid" "$app" 2>/dev/null || true
[ -n "${ESSAI_GARDER:-}" ] || xcrun simctl uninstall "$udid" "$app" 2>/dev/null || true
xcrun simctl install "$udid" build/derived/Build/Products/Debug-iphonesimulator/EssaiHorsLigne.app
data=$(xcrun simctl get_app_container "$udid" "$app" data)
before=$(ls "$data/Documents" 2>/dev/null | grep -c '^fini-' || true)
xcrun simctl launch "$udid" "$app" "$@" >/dev/null

i=0
while [ "$(ls "$data/Documents" 2>/dev/null | grep -c '^fini-' || true)" -le "$before" ]; do
  i=$((i + 1))
  [ "$i" -le "${ESSAI_ATTENTE:-120}" ] || { echo "no end mark after ${ESSAI_ATTENTE:-120} s" >&2; break; }
  sleep 1
done
sleep 2
mkdir -p resultats
last=$(ls "$data/Documents" | grep '^rapport-' | sort -t- -k2 -n | tail -1)
cp "$data/Documents/$last" "resultats/$label.json"
xcrun simctl io "$udid" screenshot "resultats/$label.png" >/dev/null 2>&1
echo "resultats/$label.json ($last)"
