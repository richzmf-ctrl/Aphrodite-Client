#!/usr/bin/env bash
# Builds an UNSIGNED APHRODITE_CLIENT_V0.1.6.ipa for arm64 iPhones.
# Sign it afterwards with Signulous, Sideloadly, AltStore or your own Apple Developer certificate.
#
# Requirements: macOS with Xcode 16+ (Xcode 26 recommended), XcodeGen (brew install xcodegen).
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="0.1.6"
NAME="APHRODITE_CLIENT_V${VERSION}"
command -v xcodegen >/dev/null || { echo "Install XcodeGen: brew install xcodegen"; exit 1; }
xcodegen generate
rm -rf build/DerivedData build/Payload "build/${NAME}.ipa"
mkdir -p build
xcodebuild -project Aphrodite.xcodeproj -scheme Aphrodite -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" ARCHS=arm64 \
  build 2>&1 | tee build/build-log.txt | grep -E "error:|warning: unre|\*\* BUILD" || true
APP="build/DerivedData/Build/Products/Release-iphoneos/Aphrodite.app"
[ -d "$APP" ] || { echo "Build failed — see build/build-log.txt"; grep -E "error:" build/build-log.txt | head -50; exit 1; }
# Ad-hoc signature (no identity). Re-signers such as Signulous replace it with your certificate.
codesign --force --sign - --timestamp=none "$APP" && codesign -dv "$APP" 2>&1 | head -3 || true
mkdir -p build/Payload
cp -R "$APP" build/Payload/
(cd build && zip -qry "${NAME}.ipa" Payload)
shasum -a 256 "build/${NAME}.ipa" | tee "build/${NAME}.ipa.sha256"
lipo -info "$APP/Aphrodite" || true
echo "Built build/${NAME}.ipa (unsigned)"
