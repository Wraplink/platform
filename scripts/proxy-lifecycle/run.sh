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
go test -count=1 -v -timeout 3m ./backend/internal/proxycredentials -run '^TestConnectLifecycle$'
