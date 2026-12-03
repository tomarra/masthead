#!/bin/bash
# Prints the UDID of a dedicated "Masthead CI" iPhone simulator on the newest iOS 27 runtime,
# creating it if needed, and boots it. Booting before xcodebuild avoids "Busy (Application
# failed preflight checks)" launch failures, and its own simulator keeps CI apart from local
# runs and from other projects on the same runner.
set -euo pipefail

NAME="Masthead CI"
DEVICE_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"

# Skip device-specific runtimes (such as iOS-27-2-iPhone19-4) that can't run DEVICE_TYPE.
runtime=$(xcrun simctl list runtimes -j | DEVICE_TYPE="$DEVICE_TYPE" python3 -c '
import json, os, sys
runtimes = [r for r in json.load(sys.stdin)["runtimes"]
            if r["isAvailable"] and r["platform"] == "iOS" and r["version"].startswith("27.")
            and any(d["identifier"] == os.environ["DEVICE_TYPE"] for d in r.get("supportedDeviceTypes", []))]
runtimes.sort(key=lambda r: [int(p) for p in r["version"].split(".")])
print(runtimes[-1]["identifier"] if runtimes else "")
')
if [ -z "$runtime" ]; then
  echo "No iOS 27 simulator runtime installed." >&2
  exit 1
fi

udid=$(xcrun simctl list devices -j | python3 -c "
import json, sys
devices = json.load(sys.stdin)['devices'].get('$runtime', [])
print(next((d['udid'] for d in devices if d['name'] == '$NAME' and d['isAvailable']), ''))
")
if [ -z "$udid" ]; then
  udid=$(xcrun simctl create "$NAME" "$DEVICE_TYPE" "$runtime")
fi

xcrun simctl bootstatus "$udid" -b > /dev/null
echo "$udid"
