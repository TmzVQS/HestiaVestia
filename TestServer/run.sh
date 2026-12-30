#!/bin/bash
# Lance un vrai Home Assistant jetable avec les appareils simulés. Compte : test / test-logis.
#   ./run.sh start | stop
# Lance aussi un serveur neuf, sans compte, pour essayer la restauration (port suivant).
set -euo pipefail
cd "$(dirname "$0")"
NAME=logis-ha-test; PORT="${PORT:-18123}"; BASE="http://127.0.0.1:$PORT"
BOX=$(command -v podman || command -v docker); NEW=$((PORT + 1))
"$BOX" rm -f "$NAME" "$NAME-neuf" >/dev/null 2>&1 || true
rm -rf .run .neuf
[ "${1:-start}" = stop ] && exit 0
mkdir -p .run .neuf && cp -R configuration.yaml custom_components .run/
[ -z "${ALL:-}" ] || printf '\ndemo:\n' >> .run/configuration.yaml # ALL=1 : un appareil de chaque genre
echo "[]" > .run/automations.yaml; echo "[]" > .run/scenes.yaml; echo "{}" > .run/scripts.yaml
"$BOX" run -d --name "$NAME-neuf" -e TZ=Europe/Paris -v "$PWD/.neuf:/config" -p "127.0.0.1:$NEW:8123" ghcr.io/home-assistant/home-assistant:2026.12.4 >/dev/null
"$BOX" run -d --name "$NAME" -e TZ=Europe/Paris -v "$PWD/.run:/config" -p "127.0.0.1:$PORT:8123" ghcr.io/home-assistant/home-assistant:2026.12.4 >/dev/null
for _ in $(seq 90); do curl -sf "$BASE/api/onboarding" >/dev/null && break; sleep 2; done
CODE=$(curl -sf "$BASE/api/onboarding/users" -H 'Content-Type: application/json' -d "{\"client_id\":\"$BASE/\",\"name\":\"Test\",\"username\":\"test\",\"password\":\"test-logis\",\"language\":\"fr\"}" | python3 -c 'import json,sys;print(json.load(sys.stdin)["auth_code"])')
TOKEN=$(curl -sf "$BASE/auth/token" -d "grant_type=authorization_code&code=$CODE&client_id=$BASE/" | python3 -c 'import json,sys;print(json.load(sys.stdin)["access_token"])')
for s in core_config analytics; do curl -sf -X POST "$BASE/api/onboarding/$s" -H "Authorization: Bearer $TOKEN" >/dev/null || true; done
curl -sf -X POST "$BASE/api/onboarding/integration" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d "{\"client_id\":\"$BASE/\",\"redirect_uri\":\"$BASE/\"}" >/dev/null || true
FLOW=$(curl -sf "$BASE/api/config/config_entries/flow" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"handler":"logis_sim"}' | python3 -c 'import json,sys;print(json.load(sys.stdin)["flow_id"])')
[ -n "${NO_DEVICES:-}" ] || curl -sf "$BASE/api/config/config_entries/flow/$FLOW" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"host":"1.2.3.4","token":"bon"}' >/dev/null
echo "Prêt : $BASE"
echo "$TOKEN" > .run/token
