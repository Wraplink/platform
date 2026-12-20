#!/usr/bin/env bash
# Simulate Compose. Never access a Docker daemon or a real installation.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture/scripts" "$fixture/services/backend/migrations"
cp "$root/scripts/"{deploy.sh,check-accounting.py} "$fixture/scripts/"
touch "$fixture/.env"
export PATH="$fixture:$PATH" FIXTURE_LOG="$fixture/log"
cat > "$fixture/docker" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *'config --environment') echo DNS_TLS_CERT_DIR=/fixture; echo MAIL_CENTER_ENABLED=true ;;
  *'config --format json') echo '{"services":{}}' ;;
  *' up '*) echo "$*" >> "$FIXTURE_LOG"; exit "${RESULT:-0}" ;;
  *) exit 99 ;;
esac
STUB
chmod +x "$fixture/docker"
deploy=(bash "$fixture/scripts/deploy.sh" prod)
if "${deploy[@]}" --backend-only 2>/dev/null; then exit 1; fi
if "${deploy[@]}" --typo 2>/dev/null; then exit 1; fi
test ! -e "$FIXTURE_LOG"
echo 'SELECT 1;' > "$fixture/services/backend/migrations/000138_gaming_dns.up.sql"
if RESULT=1 "${deploy[@]}" --backend-only; then exit 1; fi
"${deploy[@]}" --backend-only
"${deploy[@]}" --web-only
test "$(wc -l < "$FIXTURE_LOG")" = 3
test "$(grep -c 'compose.prod.yml .*compose.dot.yml .*compose.mail.yml up -d --build backend$' "$FIXTURE_LOG")" = 2
grep -q 'up -d --build --no-deps web$' "$FIXTURE_LOG"

# Inspect the actual dependency graph using only fixture configuration.
mkdir "$fixture/model"
cp "$root/compose.yml" "$root/compose.prod.yml" "$fixture/model/"
cd "$fixture/model"
cat > .env <<'ENV'
POSTGRES_DB=fixture
POSTGRES_USER=fixture
POSTGRES_PASSWORD=fixture
DNS_CONTROL_API_TOKEN=fixture
FRONTEND_URL=https://example.invalid
ENV
export PATH="${PATH#*:}"
docker compose --env-file .env -f compose.yml -f compose.prod.yml config --format json | python3 -c '
import json, sys
services = json.load(sys.stdin)["services"]
assert services["backend"]["depends_on"]["migrate"]["condition"] == "service_completed_successfully"
migrate = services["migrate"]
assert migrate["depends_on"]["postgres"]["condition"] == "service_healthy"
assert migrate["command"][-1] == "up"
assert any(v["target"] == "/migrations" and v["source"].endswith("/services/backend/migrations") and v["read_only"] for v in migrate["volumes"])
'
