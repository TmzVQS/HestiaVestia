#!/bin/bash
# Construit dist/Logis.app (Mac, signée avec le certificat local) et dist/Logis.ipa (à signer, par exemple avec MacWiFiSigner).
set -euo pipefail
cd "$(dirname "$0")/.."; xcodegen -q; rm -rf dist; mkdir -p dist
ID="TmzVQS Local Signing"; security find-identity -p codesigning | grep -q "$ID" || ID="-"
xcodebuild -quiet -project Logis.xcodeproj -scheme Logis -configuration Release -destination 'generic/platform=macOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
cp -R build/Build/Products/Release/Logis.app dist/
strip -Sx dist/Logis.app/Contents/MacOS/Logis
codesign --force --options runtime --entitlements Resources/Logis-macOS.entitlements -s "$ID" dist/Logis.app
xcodebuild -quiet -project Logis.xcodeproj -scheme Logis -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
mkdir -p dist/Payload; cp -R build/Build/Products/Release-iphoneos/Logis.app dist/Payload/
strip -Sx dist/Payload/Logis.app/Logis
(cd dist && zip -qry Logis.ipa Payload && rm -rf Payload)
if grep -raqE "/Users/[a-z]+" dist/Logis.app; then echo "Attention : un chemin personnel est resté dans l'app."; exit 1; fi
codesign --verify --deep --strict dist/Logis.app
(cd dist && ditto -c -k --keepParent Logis.app Logis-mac.zip)
ls -lh dist
