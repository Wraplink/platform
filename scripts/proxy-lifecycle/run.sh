#!/usr/bin/env bash
# Use only a disposable, fully migrated PostgreSQL database.
set -euo pipefail
: "${TEST_DATABASE_URL:?set a disposable test database URL}"
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for repo in backend edge-proxy; do
  mkdir "$tmp/$repo"
  cp -R "$root/$repo"/{go.mod,go.sum,internal} "$tmp/$repo/"
done
cp "$here/bridge.go.txt" "$tmp/edge-proxy/bridge.go"
cp "$here/lifecycle.go.txt" "$tmp/backend/internal/proxycredentials/lifecycle_test.go"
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
