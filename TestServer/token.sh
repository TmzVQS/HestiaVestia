#!/bin/bash
# Affiche un jeton d'accès frais du serveur de test.
B="http://127.0.0.1:${PORT:-18123}"; J='Content-Type: application/json'; g(){ python3 -c "import json,sys;print(json.load(sys.stdin)['$1'])"; }
F=$(curl -s $B/auth/login_flow -H "$J" -d "{\"client_id\":\"$B/\",\"redirect_uri\":\"$B/\",\"handler\":[\"homeassistant\",null]}" | g flow_id)
C=$(curl -s $B/auth/login_flow/$F -H "$J" -d "{\"client_id\":\"$B/\",\"username\":\"test\",\"password\":\"test-logis\"}" | g result)
curl -s $B/auth/token -d "grant_type=authorization_code&code=$C&client_id=$B/" | g access_token
