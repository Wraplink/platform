#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
mode="${1:-dev}"
case "$mode" in
  dev) files=(-f compose.yml -f compose.dev.yml -f compose.dns.yml) ;;
  prod) files=(-f compose.yml -f compose.prod.yml) ;;
  dns) files=(-f compose.yml -f compose.dns.yml) ;;
  edge) files=(-f compose.edge.yml) ;;
  *) echo "Usage: bash scripts/deploy.sh [dev|prod|dns|edge]" >&2; exit 2 ;;
esac
if [[ ! -f .env ]]; then echo "First run: bash scripts/init-env.sh" >&2; exit 1; fi
if [[ "$mode" == prod ]]; then
  mkdir -p nginx/generated/api-vhosts
  bash scripts/detect-public-ip.sh
fi
if [[ "$mode" == prod && ! -s nginx/generated/default.conf ]]; then
  # setup-ssl.sh checks for an existing certificate inside its Docker volume.
  # Do not inspect root-owned certificate directories from the host account.
  bash scripts/setup-ssl.sh
fi
if [[ "$mode" == dns ]]; then
  docker compose --env-file .env "${files[@]}" up -d --build --no-deps dns-control
else
  docker compose --env-file .env "${files[@]}" up -d --build
fi
