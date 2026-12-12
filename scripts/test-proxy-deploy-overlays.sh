#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
cp "$root/scripts/deploy.sh" "$fixture/deploy.sh"
# Preserve the deployment script's directory layout.
mkdir "$fixture/scripts"
mv "$fixture/deploy.sh" "$fixture/scripts/"
touch "$fixture/.env"
unset HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy
export FIXTURE_LOG="$fixture/args"
export PATH="$fixture:$PATH"
cat > "$fixture/docker" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *'config --environment') printf '%s\n' "${FIXTURE_ENV:-}" ;;
  *'ps -aq edge-proxy') printf '%s\n' "${FIXTURE_CONTAINER:-}" ;;
  inspect*) printf '%s\n' "${FIXTURE_RUNNING:-}" ;;
  *' build '*) printf '%s\n' "$*" >> "$FIXTURE_LOG.build"; printf '%s\n' "${HTTP_PROXY:-}" > "$FIXTURE_LOG.env"; exit "${FIXTURE_BUILD_EXIT:-0}" ;;
  *' up '*) printf '%s\n' "$*" > "$FIXTURE_LOG" ;;
esac
STUB
chmod +x "$fixture/docker"

export FIXTURE_CONTAINER=existing
export FIXTURE_RUNNING=$'EDGE_PROXY_HTTP_ENABLED=true\nEDGE_PROXY_SOCKS5_ENABLED=true\nEDGE_PROXY_SOCKS5_UDP_ENABLED=true'
bash "$fixture/scripts/deploy.sh" proxy
grep -q -- '-f compose.proxy-http.yml' "$FIXTURE_LOG"
grep -q -- '-f compose.proxy-socks5.yml' "$FIXTURE_LOG"
grep -q -- '-f compose.proxy-socks5-udp.yml' "$FIXTURE_LOG"

export FIXTURE_ENV=$'EDGE_PROXY_HTTP_ENABLED=false\nEDGE_PROXY_SOCKS5_UDP_ENABLED=false'
bash "$fixture/scripts/deploy.sh" proxy
! grep -q 'compose.proxy-http.yml\|compose.proxy-socks5-udp.yml' "$FIXTURE_LOG"
grep -q 'compose.proxy-socks5.yml' "$FIXTURE_LOG"

unset FIXTURE_CONTAINER FIXTURE_RUNNING FIXTURE_ENV
bash "$fixture/scripts/deploy.sh" proxy --http
grep -q 'compose.proxy-http.yml' "$FIXTURE_LOG"

for key in EDGE_PROXY_HTTP_ENABLED EDGE_PROXY_SOCKS5_ENABLED EDGE_PROXY_SOCKS5_UDP_ENABLED; do
  rm -f "$FIXTURE_LOG"
  if FIXTURE_ENV="$key=invalid" bash "$fixture/scripts/deploy.sh" proxy --http 2>"$fixture/error"; then
    echo "Expected invalid $key to fail" >&2
    exit 1
  fi
  grep -q "Invalid $key" "$fixture/error"
  test ! -e "$FIXTURE_LOG"
done

# Exercise optional build proxies in every deployment mode without real Docker.
mkdir -p "$fixture/nginx/generated"
touch "$fixture/nginx/generated/default.conf"
printf 'exit 0\n' > "$fixture/scripts/detect-public-ip.sh"
printf 'exit 0\n' > "$fixture/scripts/setup-ssl.sh"
export HTTP_PROXY=http://user:fixture-secret@proxy.invalid:3128
export HTTPS_PROXY="$HTTP_PROXY" NO_PROXY=localhost,127.0.0.1
export http_proxy="$HTTP_PROXY" https_proxy="$HTTPS_PROXY" no_proxy="$NO_PROXY"
for mode in dev prod dns edge proxy; do
  rm -f "$FIXTURE_LOG" "$FIXTURE_LOG.build"
  bash "$fixture/scripts/deploy.sh" "$mode"
  for key in HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy; do
    grep -q -- "--build-arg $key" "$FIXTURE_LOG.build"
  done
  grep -q -- 'up -d --no-build' "$FIXTURE_LOG"
  ! grep -q 'fixture-secret' "$FIXTURE_LOG" "$FIXTURE_LOG.build"
  test "$(cat "$FIXTURE_LOG.env")" = "$HTTP_PROXY"
  if [[ "$mode" == dns ]]; then
    grep -q 'dns-control$' "$FIXTURE_LOG.build"
    grep -q -- '--no-deps dns-control' "$FIXTURE_LOG"
  fi
done
rm -f "$FIXTURE_LOG" "$FIXTURE_LOG.build"
bash "$fixture/scripts/deploy.sh" proxy --image --http
test ! -e "$FIXTURE_LOG.build"
grep -q -- '--no-build --pull always' "$FIXTURE_LOG"
grep -q 'compose.proxy-http.yml' "$FIXTURE_LOG"
rm -f "$FIXTURE_LOG"
if FIXTURE_BUILD_EXIT=1 bash "$fixture/scripts/deploy.sh" proxy; then
  echo "Expected failed build to prevent deployment" >&2
  exit 1
fi
test ! -e "$FIXTURE_LOG"
unset HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy
rm -f "$FIXTURE_LOG.build"
bash "$fixture/scripts/deploy.sh" proxy
test ! -e "$FIXTURE_LOG.build"
grep -q -- 'up -d --build' "$FIXTURE_LOG"
