#!/usr/bin/env bash
set -euo pipefail

platform_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source_dir=${EDGE_PROXY_SOURCE:-"$platform_dir/services/edge-proxy"}
installer="$source_dir/scripts/install-certbot-hook.sh"
[[ -f "$installer" ]] || {
    echo 'Check out an approved Edge Proxy release with TLS reload support and set EDGE_PROXY_SOURCE if needed.' >&2
    exit 1
}
exec bash "$installer" "$@"
