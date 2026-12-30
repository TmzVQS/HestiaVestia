#!/bin/bash
# Tests sur Mac. Avec TestServer/run.sh lancé, ajoute les tests contre le vrai Home Assistant : ./tools/test.sh server
# Contre un Home Assistant OS neuf (machine virtuelle, sans compte) : ./tools/test.sh haos http://adresse:8123
cd "$(dirname "$0")/.."; xcodegen -q
[ "$1" = server ] && export TEST_RUNNER_LOGIS_HA="http://127.0.0.1:${PORT:-18123}" TEST_RUNNER_LOGIS_HA_NEW="http://127.0.0.1:$((${PORT:-18123} + 1))"
[ "$1" = haos ] && export TEST_RUNNER_LOGIS_HAOS="$2" ONLY="-only-testing:HestiaVestiaTests/NewServerTests"
xcodebuild -project HestiaVestia.xcodeproj -scheme HestiaVestia -destination 'platform=macOS' -derivedDataPath "${BUILD:-build}" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual $ONLY test 2>&1 | grep -v "\[Connection\]" | grep -E "error:|Test Case.*(passed|failed|skipped)|Executed|TEST (SUCC|FAIL)|crash" | sort -u
