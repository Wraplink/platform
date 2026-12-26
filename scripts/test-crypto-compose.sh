#!/usr/bin/env bash
# Render only isolated sample settings. Never start services or print secrets.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/{.env,compose.yml,compose.crypto.yml,api,webhook}; rmdir "$tmp"' EXIT
cp compose.yml compose.crypto.yml "$tmp/"
cp .env.example "$tmp/.env"
cd "$tmp"
touch api webhook
compose() {
  env -i PATH="$PATH" HOME="$HOME" docker compose --env-file .env -f compose.yml "$@"
}
check() {
  python3 -c '
import json,sys
cfg=json.load(sys.stdin)
backend=cfg["services"]["backend"]
assert backend["environment"]["WRAPLINK_CRYPTO_ENABLED"]=="false"
if sys.argv[1]=="overlay":
    assert {s["source"] for s in backend["secrets"]} >= {"btcpay_api","btcpay_webhook"}
    for key in ("btcpay_api","btcpay_webhook"):
        assert cfg["secrets"][key]["file"].endswith("/"+key.split("_")[1])
' "$1"
}
compose config --format json | check base
cat >>.env <<ENV

BTCPAY_URL=https://gateway.invalid
BTCPAY_STORE=fixture
TRON_RECEIVING_ADDRESSES=fixture
BTCPAY_API_FILE=$tmp/api
BTCPAY_WEBHOOK_FILE=$tmp/webhook
ENV
if compose -f compose.crypto.yml config --quiet 2>/dev/null; then
  echo "RPC endpoint should be required" >&2
  exit 1
fi
echo TRON_RPC_URL=https://node.invalid >>.env
compose -f compose.crypto.yml config --format json | check overlay
