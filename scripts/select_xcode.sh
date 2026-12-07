#!/usr/bin/env bash
# Selects the newest installed Xcode (prefers Xcode 26+ for the on-device FoundationModels SDK).
set -euo pipefail
latest=$(ls -d /Applications/Xcode*.app 2>/dev/null | grep -v -i beta | sort -V | tail -1 || true)
if [ -z "$latest" ]; then latest=$(ls -d /Applications/Xcode*.app | sort -V | tail -1); fi
echo "Selecting $latest"
sudo xcode-select -s "$latest/Contents/Developer"
xcodebuild -version
