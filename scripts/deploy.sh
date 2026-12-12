#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
# Forward optional host proxy settings only to image builds.
# Docker daemon registry pulls require separate daemon proxy configuration.
build_args=()
for key in HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy; do
  if [[ -v "$key" ]]; then
    build_args+=(--build-arg "$key")
    export "$key"
  fi
done
mode="${1:-dev}"
case "$mode" in
  dev) files=(-f compose.yml -f compose.dev.yml -f compose.dns.yml) ;;
  prod) files=(-f compose.yml -f compose.prod.yml) ;;
  dns) files=(-f compose.yml -f compose.dns.yml) ;;
  edge) files=(-f compose.edge.yml) ;;
  proxy) files=(-f compose.proxy.yml) ;;
  *) echo "Usage: bash scripts/deploy.sh [dev|prod|dns|edge|proxy [--image] [--http]]" >&2; exit 2 ;;
esac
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
  if [[ "${options[0]}" == --build && ${#build_args[@]} -gt 0 ]]; then
    "${proxy_command[@]}" build "${build_args[@]}" edge-proxy
    options=(--no-build)
  fi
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
  unset compose_env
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
if (( ${#build_args[@]} > 0 )); then
  if [[ "$mode" == dns ]]; then
    docker compose --env-file .env "${files[@]}" build "${build_args[@]}" dns-control
    docker compose --env-file .env "${files[@]}" up -d --no-build --no-deps dns-control
  else
    docker compose --env-file .env "${files[@]}" build "${build_args[@]}"
    docker compose --env-file .env "${files[@]}" up -d --no-build
  fi
  exit
fi
if [[ "$mode" == dns ]]; then
  docker compose --env-file .env "${files[@]}" up -d --build --no-deps dns-control
else
  docker compose --env-file .env "${files[@]}" up -d --build
fi
