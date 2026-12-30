#!/bin/bash
# Tests sur Mac. Avec TestServer/run.sh lancé, ajoute les tests contre le vrai Home Assistant : ./tools/test.sh server
cd "$(dirname "$0")/.."; xcodegen -q
[ "$1" = server ] && export TEST_RUNNER_LOGIS_HA="http://127.0.0.1:${PORT:-18123}"
xcodebuild -project Logis.xcodeproj -scheme Logis -destination 'platform=macOS' -derivedDataPath build CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual test 2>&1 | grep -E "error:|Test Case.*(passed|failed|skipped)|Executed|TEST (SUCC|FAIL)|crash" | sort -u
