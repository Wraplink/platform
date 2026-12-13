#!/usr/bin/env bash
# Provision a new database for every invocation. Never accept an external DSN.
set -euo pipefail
unset DATABASE_URL TEST_DATABASE_URL PGHOST PGHOSTADDR PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGPASSFILE PGOPTIONS
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
tmp=$(mktemp -d)
db=""
cleanup() {
  if [[ -n "$db" ]]; then docker rm -f "$db" >/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
export PROXY_LAB_PASSWORD
PROXY_LAB_PASSWORD=$(openssl rand -hex 24)
db=$(docker run --rm -d --tmpfs /var/lib/postgresql/data:rw \
  -e POSTGRES_DB=proxy_lifecycle_test -e POSTGRES_USER=proxy_lab \
  -e POSTGRES_PASSWORD="$PROXY_LAB_PASSWORD" -p 127.0.0.1::5432 postgres:17-alpine)
export PROXY_LAB_PORT
PROXY_LAB_PORT=$(docker port "$db" 5432/tcp | sed -n 's/^127\.0\.0\.1://p')
[[ $PROXY_LAB_PORT =~ ^[0-9]+$ ]]
for attempt in {1..60}; do
  if docker exec "$db" pg_isready -h 127.0.0.1 -U proxy_lab -d proxy_lifecycle_test >/dev/null; then break; fi
  sleep 1
done
cat "$root"/backend/migrations/*.up.sql | docker exec -i "$db" \
  psql -X -q -v ON_ERROR_STOP=1 -U proxy_lab -d proxy_lifecycle_test
for repo in backend edge-proxy; do
  mkdir "$tmp/$repo"
  cp -R "$root/$repo"/{go.mod,go.sum,internal} "$tmp/$repo/"
done
cp "$here/bridge.go.txt" "$tmp/edge-proxy/bridge.go"
cp "$here/lifecycle.go.txt" "$tmp/backend/internal/proxycredentials/lifecycle_test.go"
export PROXY_LAB_ROOT="$root"
cd "$tmp"
go work init ./backend ./edge-proxy
if [[ ${TEST_CLOCK_MATRIX:-0} == 1 ]]; then
  # Each process gets its own limiter and one real ticket-bound CONNECT.
  go test -c -o ./clock-test ./backend/internal/proxycredentials
  result=0
  for skew in -100 -84.655 -80 0 80 84.655 100; do
    for delay in 0 60 95 125; do
      TEST_EDGE_SKEW_MS=$skew TEST_REPORT_DELAY_MS=$delay \
        ./clock-test -test.run '^TestConnectLifecycle$' -test.v -test.timeout=30s || result=1
    done
  done
  exit "$result"
fi
go test -count=1 -v -timeout 3m ./backend/internal/proxycredentials -run '^TestConnectLifecycle$'
