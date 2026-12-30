#!/bin/bash
# ./tools/build.sh mac|ios : compile et n'affiche que les erreurs et avertissements.
cd "$(dirname "$0")/.."; xcodegen -q
[ "$1" = ios ] && D='generic/platform=iOS Simulator' || D='platform=macOS'
xcodebuild -project HestiaVestia.xcodeproj -scheme HestiaVestia -destination "$D" -derivedDataPath build CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build 2>&1 | grep -E "^/.*(error|warning):|BUILD" | sort -u | head -60
