#!/usr/bin/env bash
# Runs the XCTest suite on an iOS Simulator and writes results to build/test-results.txt
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
best=None
for rt,devs in d.items():
    if "iOS" not in rt: continue
    for x in devs:
        if x["name"].startswith("iPhone 16 Pro") and not x["name"].endswith("Max"): best=x["udid"]
        elif best is None and x["name"].startswith("iPhone"): best=x["udid"]
print(best or "")')
echo "Simulator: $UDID"
rm -rf build/Tests.xcresult
xcodebuild test -project Aphrodite.xcodeproj -scheme Aphrodite -destination "id=$UDID" \
  -resultBundlePath build/Tests.xcresult CODE_SIGNING_ALLOWED=NO 2>&1 | tee build/test-log.txt | grep -E "Test Case|Executed|error:|\*\* TEST" | tee build/test-results.txt
status=${PIPESTATUS[0]}
echo "xcodebuild test exit status: $status" | tee -a build/test-results.txt
exit $status
