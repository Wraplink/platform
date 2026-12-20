#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
mode="${1:-dev}"
case "$mode" in
  dev) files=(-f compose.yml -f compose.dev.yml -f compose.dns.yml) ;;
  prod)
    files=(-f compose.yml -f compose.prod.yml)
    case "${2:-}" in
      ""|--backend-only|--web-only) ;;
      *) echo "Unknown production deployment target" >&2; exit 2 ;;
    esac
    if (( $# > 2 )); then echo "Choose one production target" >&2; exit 2; fi
    ;;
  dns) files=(-f compose.yml -f compose.dns.yml) ;;
  edge) files=(-f compose.edge.yml) ;;
  proxy) files=(-f compose.proxy.yml) ;;
  *) echo "Usage: bash scripts/deploy.sh [dev|prod [--backend-only|--web-only]|dns|edge|proxy [--image] [--http]]" >&2; exit 2 ;;
esac
# Resolve Compose settings without sourcing .env as shell code.
# Export explicit build proxies for the CLI-side registry token exchange.
if [[ -f .env ]]; then
  proxy_env=$(docker compose --env-file .env "${files[@]}" config --environment)
  for scheme in HTTP HTTPS; do
    value=$(sed -n "s/^BUILD_${scheme}_PROXY=//p" <<< "$proxy_env")
    if [[ -n "$value" ]]; then
      export "${scheme}_PROXY=$value" "${scheme,,}_proxy=$value"
    fi
  done
  if [[ -n "${HTTP_PROXY:-}${HTTPS_PROXY:-}" ]]; then
    export NO_PROXY="localhost,127.0.0.1,::1,postgres,backend,web,dns-control,nginx${NO_PROXY:+,$NO_PROXY}"
    export no_proxy="$NO_PROXY"
  fi
  unset proxy_env scheme value
fi
if [[ "$mode" == proxy ]]; then
  shift
  options=(--build)
  http=false
  for option in "$@"; do
    case "$option" in
      --http) http=true ;;
      --image) options=(--no-build --pull always) ;;
      *) echo "Usage: bash scripts/deploy.sh proxy [--image] [--http]" >&2; exit 2 ;;
    esac
  done
  proxy_command=(docker compose --env-file .env -p "${EDGE_PROXY_PROJECT_NAME:-wraplink-proxy}" "${files[@]}")
  if [[ ! -f .env ]]; then
    echo "Create the Proxy host .env as described in docs/edge-proxy.md" >&2
    exit 1
  fi
  compose_env=$("${proxy_command[@]}" config --environment)
  existing=$("${proxy_command[@]}" ps -aq edge-proxy)
  running_env=""
  if [[ -n "$existing" ]]; then
    running_env=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$existing")
  fi
  for key in EDGE_PROXY_HTTP_ENABLED EDGE_PROXY_SOCKS5_ENABLED EDGE_PROXY_SOCKS5_UDP_ENABLED; do
    setting=$(grep "^${key}=" <<< "$compose_env" || true)
    if [[ -z "$setting" ]]; then
      setting=$(grep "^${key}=" <<< "$running_env" || true)
    fi
    case "$setting" in
      ""|"$key=true"|"$key=false") ;;
      *) echo "Invalid $key: expected true or false" >&2; exit 2 ;;
    esac
  done
  enabled() {
    local key=$1
    if grep -qx "${key}=true" <<< "$compose_env"; then
      return 0
    fi
    if grep -q "^${key}=" <<< "$compose_env"; then
      return 1
    fi
    grep -qx "${key}=true" <<< "$running_env"
  }
  if enabled EDGE_PROXY_SOCKS5_ENABLED; then proxy_command+=(-f compose.proxy-socks5.yml); fi
  if enabled EDGE_PROXY_SOCKS5_UDP_ENABLED; then
  enabled EDGE_PROXY_SOCKS5_ENABLED || { echo "SOCKS5 UDP requires EDGE_PROXY_SOCKS5_ENABLED=true" >&2; exit 2; }
  proxy_command+=(-f compose.proxy-socks5-udp.yml)
fi
  if [[ "$http" == true ]] || enabled EDGE_PROXY_HTTP_ENABLED; then proxy_command+=(-f compose.proxy-http.yml); fi
  unset compose_env running_env
  "${proxy_command[@]}" up -d "${options[@]}" --wait edge-proxy
  exit
fi
if [[ ! -f .env ]]; then echo "First run: bash scripts/init-env.sh" >&2; exit 1; fi
# Resolve .env using Compose rather than executing it as shell code.
# A configured certificate directory opts DNS deployments into DoT.
if [[ "$mode" != edge ]]; then
  compose_env="$(docker compose --env-file .env "${files[@]}" config --environment)"
  if grep -q '^DNS_TLS_CERT_DIR=.' <<< "$compose_env"; then
    if [[ "$mode" == prod ]]; then
      files+=(-f compose.dns.yml)
    fi
    files+=(-f compose.dot.yml)
  fi
  if [[ "$mode" == prod || "$mode" == dev ]] && grep -qx MAIL_CENTER_ENABLED=true <<< "$compose_env"; then
    files+=(-f compose.mail.yml)
    if grep -qx MAIL_AV_ENABLED=true <<< "$compose_env"; then
      files+=(-f compose.mail-av.yml)
    fi
  fi
  unset compose_env
fi
compose=(docker compose --env-file .env "${files[@]}")
"${compose[@]}" config --format json | python3 scripts/check-accounting.py
if [[ "$mode" == edge ]]; then
  "${compose[@]}" build edge-agent
  "${compose[@]}" run --rm --no-deps edge-agent -config /etc/edge-agent/config.yml -check-accounting
  "${compose[@]}" up -d --no-build --wait edge-agent
  exit
fi
# Staged upgrades of an existing installation. Keep the backend's migration
# dependency and avoid recreating DNS, nginx or Web before the fleet is ready.
if [[ "$mode" == prod && "${2:-}" == --backend-only ]]; then
  if [[ ! -s services/backend/migrations/000138_gaming_dns.up.sql ]]; then
    echo "Backend checkout lacks migration 000138. Update services/backend first." >&2
    exit 1
  fi
  "${compose[@]}" up -d --build backend
  exit
fi
if [[ "$mode" == prod && "${2:-}" == --web-only ]]; then
  "${compose[@]}" up -d --build --no-deps web
  exit
fi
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
