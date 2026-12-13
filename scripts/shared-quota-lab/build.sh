#!/usr/bin/env bash
set -euo pipefail

lab_dir="$(cd "$(dirname "$0")" && pwd)"
workspace="$(cd "$lab_dir/../../.." && pwd)"
: "${WRAPLINK_LAB_BIN_DIR:?Set the output directory for the four lab binaries}"
: "${WRAPLINK_LAB_ROLLBACK_REF:?Set the previously verified Edge Proxy revision to exercise}"
mkdir -p "$WRAPLINK_LAB_BIN_DIR"
bin="$(cd "$WRAPLINK_LAB_BIN_DIR" && pwd)"
archive="$(mktemp -d)"
trap 'rm -rf "$archive"' EXIT

(cd "$workspace/backend" && go build -o "$bin/backend" ./cmd/api)
(cd "$workspace/edge-proxy" && go build -o "$bin/edge-proxy" ./cmd/edge-proxy)
(cd "$workspace/edge-agent" && CGO_ENABLED=0 go test -c ./internal/dataplane -o "$bin/quota-node.test")
CGO_ENABLED=0 go build -o "$bin/probe" "$lab_dir/probe.go"
git -C "$workspace/edge-proxy" archive "$WRAPLINK_LAB_ROLLBACK_REF" | tar -x -C "$archive"
(cd "$archive" && go build -buildvcs=false -o "$bin/edge-proxy-rollback" ./cmd/edge-proxy)

# Keep the user's DNS Control checkout unchanged.
mkdir -p "$archive/dns/cmd/quota-dns"
cp -R "$workspace/dns-control/internal" "$workspace/dns-control/go.mod" "$workspace/dns-control/go.sum" "$archive/dns/"
cp "$lab_dir/dns.go.txt" "$archive/dns/cmd/quota-dns/main.go"
(cd "$archive/dns" && CGO_ENABLED=0 go build -buildvcs=false -o "$bin/quota-dns" ./cmd/quota-dns)
