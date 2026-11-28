#!/usr/bin/env bash
# Records App Store App Previews of Fishy on the same simulators as Tools/screenshots.sh, into
# AppStore/previews/{iphone,ipad,tv}.mp4, replacing what is there. On iPhone and iPad the app runs
# with -demoPaw, so an invisible paw near-misses and catches the fish through the normal touch path;
# on Apple TV the fish just swim, swapping every few seconds. The light runs from late afternoon into
# sunset over the clip. Tools/encode_preview.swift makes each recording the size, frame rate and
# length App Store Connect wants, cropping the Dynamic Island off the top of the iPhone recording.
#
# Usage: Tools/previews.sh [seconds per preview, 15-30, default 27]
set -euo pipefail
cd "$(dirname "$0")/.."
LENGTH="${1:-27}"
BUNDLE_ID=com.colinbm.fishy
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

device() { # name → UDID of a simulator Tools/screenshots.sh created
  xcrun simctl list devices -j | python3 -I -c "
import json, sys
for devices in json.load(sys.stdin)['devices'].values():
    for d in devices:
        if d['name'] == sys.argv[1] and d['isAvailable']: print(d['udid']); sys.exit()
sys.exit('No simulator named ' + sys.argv[1] + ': run Tools/screenshots.sh once to create it')" "$1"
}

record() { # name, platform dir, simulator UDID, width, height, top crop, launch arguments…
  local name=$1 products=$2 udid=$3 width=$4 height=$5 crop=$6
  shift 6
  echo "== $name"
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$WORK/dd/Build/Products/$products/Fishy.app"
  xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl launch "$udid" "$BUNDLE_ID" -startHour 16.8 -dayMinutes 4 "$@" >/dev/null
  sleep 2
  xcrun simctl io "$udid" recordVideo --codec=h264 --mask=ignored --force "$WORK/$name.mov" >/dev/null 2>&1 &
  local recorder=$!
  sleep $((LENGTH + 4))
  kill -INT "$recorder"
  wait "$recorder" || true
  xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl shutdown "$udid" 2>/dev/null || true
  mkdir -p AppStore/previews
  swift Tools/encode_preview.swift "$WORK/$name.mov" "AppStore/previews/$name.mp4" "$width" "$height" 1.5 "$LENGTH" "$crop"
}

echo "Building for the simulators…"
for platform in "iOS Simulator" "tvOS Simulator"; do
  xcodebuild -project Fishy.xcodeproj -scheme Fishy -configuration Debug -destination "generic/platform=$platform" \
    -derivedDataPath "$WORK/dd" build -quiet
done

record iphone Debug-iphonesimulator "$(device "Fishy Screenshots iPhone")" 886 1920 0.055 -demoPaw YES
record ipad Debug-iphonesimulator "$(device "Fishy Screenshots iPad")" 1200 1600 0 -demoPaw YES
record tv Debug-appletvsimulator "$(device "Fishy Screenshots TV")" 1920 1080 0 -swapSeconds 7
