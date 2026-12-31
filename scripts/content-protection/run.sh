#!/usr/bin/env bash
# Real binaries, isolated networking and disposable PostgreSQL only.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
for service in dns-control edge-proxy edge-agent; do
 for file in engine.go policy.go sync.go policy_test.go social.go social.json social_test.go; do
  cmp "$root/backend/protection/$file" "$root/$service/internal/protection/$file"
 done
done
tmp=$(mktemp -d)
cid=
cleanup(){
 if [[ -n "$cid" ]]; then docker rm -f "$cid" >/dev/null || true; fi
 rm -rf "$tmp"
}
trap cleanup EXIT
export CGO_ENABLED=0
for d in backend dns-control edge-proxy edge-agent;do
 bin=$d
 if [[ "$d" == backend ]];then bin=api;fi
 (cd "$root/$d"; go build -o "$tmp/$bin" "./cmd/$bin")
done
cp "$here/check.go.txt" "$tmp/check.go"
(cd "$root/dns-control";go build -o "$tmp/check" "$tmp/check.go")
cp "$root/platform/config/"{backend.yml,dns-control.yaml,edge-agent.yml} "$tmp/"
sed -i 's/allow_loopback_queries: true/allow_loopback_queries: false/' "$tmp/dns-control.yaml"
sed -i 's/    - "127.0.0.1"/    - "192.0.2.21"/' "$tmp/edge-agent.yml"
if [[ -n "${LAB_XRAY:-}" ]]; then install -m 755 "$LAB_XRAY" "$tmp/xray"; fi
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost -addext basicConstraints=critical,CA:FALSE -addext subjectAltName=IP:127.0.0.1,DNS:localhost -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
cid=$(docker run --rm -d --network none -e LAB_LOAD="${LAB_LOAD:-0}" --cap-add NET_ADMIN --tmpfs /var/lib/postgresql/data:rw -e POSTGRES_PASSWORD="$(openssl rand -hex 24)" -v "$tmp:/lab:ro" postgres:17-alpine)
for i in {1..60};do
 if docker exec "$cid" pg_isready -h 127.0.0.1 -U postgres >/dev/null; then break; fi
 sleep 1
done
cat "$root"/backend/migrations/*.up.sql "$here/seed.sql" |docker exec -i "$cid" psql -X -q -v ON_ERROR_STOP=1 -U postgres
docker exec -i "$cid" bash -se < "$here/inside.sh"
