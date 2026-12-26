#!/usr/bin/env bash
# Run only against an isolated, fully migrated test database.
set -euo pipefail
: "${TEST_DATABASE_URL:?set a disposable test database URL}"
here=$(cd "$(dirname "$0")" && pwd)
backend=$(cd "${1:?backend checkout}" && pwd)
dns=$(cd "${2:?DNS Control checkout}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
overlay() {
  python3 - "$1" "$2" <<'PY'
import json,sys
print(json.dumps({"Replace":{sys.argv[1]:sys.argv[2]}}))
PY
}
overlay "$dns/internal/dns/affinity_wire_test.go" "$here/affinity/wire.go.txt" > "$work/dns.json"
overlay "$backend/internal/dnsregistry/affinity_bridge_test.go" "$here/affinity/bridge.go.txt" > "$work/backend.json"
(cd "$dns" && go test -overlay="$work/dns.json" -c -o "$work/wire" ./internal/dns)
(cd "$backend" && WIRE_TEST="$work/wire" go test -overlay="$work/backend.json" -count=1 -v -run '^TestAffinityBridge$' ./internal/dnsregistry)
