#!/usr/bin/env bash
set -euo pipefail
xcrun simctl list devices available
device=$(xcrun simctl list -j devices available | python3 -c '
import json,sys
d=[x for r,rows in json.load(sys.stdin)["devices"].items() if "iOS-26" in r or "iOS-27" in r for x in rows if "iPhone" in x["name"]]
print(min(d,key=lambda v:0 if "16e" in v["name"] else 1)["udid"])')
xcrun simctl boot "$device" || true
xcodebuild -project Resona.xcodeproj -scheme Resona -configuration Debug \
 -destination "platform=iOS Simulator,id=$device" -derivedDataPath preview CODE_SIGNING_ALLOWED=NO build
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" preview/Build/Products/Debug-iphonesimulator/Resona.app
xcrun simctl status_bar "$device" override --time '9:41' --batteryState charged --batteryLevel 100 || true
xcrun simctl io "$device" recordVideo --codec=h264 Resona-preview.mp4 &
pid=$!
sleep 1
xcrun simctl launch "$device" org.resona.studio.ios -ResonaLanguage ar -AppleLanguages "(ar)" -RecordPreview
sleep 6
xcrun simctl io "$device" screenshot intro.png
sleep 6
xcrun simctl io "$device" screenshot main.png
sleep 14
kill -INT "$pid"
wait "$pid" || true
test -s Resona-preview.mp4
