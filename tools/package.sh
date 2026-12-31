#!/bin/bash
# Construit dist/HestiaVestia.app (Mac, signée avec le certificat local) et dist/HestiaVestia.ipa (à signer, par exemple avec MacWiFiSigner).
set -euo pipefail
cd "$(dirname "$0")/.."; xcodegen -q; rm -rf dist; mkdir -p dist
ID="TmzVQS Local Signing"; security find-identity -p codesigning | grep -q "$ID" || ID="-"
xcodebuild -quiet -project HestiaVestia.xcodeproj -scheme HestiaVestia -configuration Release -destination 'generic/platform=macOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
cp -R build/Build/Products/Release/HestiaVestia.app dist/
strip -Sx dist/HestiaVestia.app/Contents/MacOS/HestiaVestia
codesign --force --options runtime --entitlements Resources/HestiaVestia-macOS.entitlements -s "$ID" dist/HestiaVestia.app
xcodebuild -quiet -project HestiaVestia.xcodeproj -scheme HestiaVestia -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
mkdir -p dist/Payload; cp -R build/Build/Products/Release-iphoneos/HestiaVestia.app dist/Payload/
strip -Sx dist/Payload/HestiaVestia.app/HestiaVestia dist/Payload/HestiaVestia.app/PlugIns/HestiaVestiaWidget.appex/HestiaVestiaWidget
if grep -raqE "/Users/[a-z]+" dist/Payload; then echo "Attention : un chemin personnel est resté dans l'app iOS."; exit 1; fi
(cd dist && zip -qry HestiaVestia.ipa Payload && rm -rf Payload)
if grep -raqE "/Users/[a-z]+" dist/HestiaVestia.app; then echo "Attention : un chemin personnel est resté dans l'app."; exit 1; fi
codesign --verify --deep --strict dist/HestiaVestia.app
(cd dist && ditto -c -k --keepParent HestiaVestia.app HestiaVestia-mac.zip)
ls -lh dist
