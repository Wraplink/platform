export EDGE_PROXY_MAX_CONNECTIONS=2400
ip route add local 93.184.216.34/32 dev lo
export EDGE_USAGE_OUTBOX_DIR="" NETWORK_USAGE_INGEST_KEY="$POSTGRES_PASSWORD"
export APP_ENV=development FRONTEND_URL=http://localhost:3000 SECURE_COOKIES=false
export DATABASE_URL="postgres://postgres:$POSTGRES_PASSWORD@127.0.0.1/postgres?sslmode=disable"
export JWT_SECRET="$POSTGRES_PASSWORD$POSTGRES_PASSWORD" NETWORK_CONTROL_SYNC_KEY="$POSTGRES_PASSWORD" NETWORK_CONTROL_KEY="$POSTGRES_PASSWORD"
export DNS_CONTROL_API_URL=http://127.0.0.1:8080 DNS_CONTROL_API_TOKEN="$POSTGRES_PASSWORD" DNS_CONTROL_AGENT_TOKEN="$POSTGRES_PASSWORD"
export WRAPLINK_BACKEND_URL=http://127.0.0.1:7080 WRAPLINK_CONTENT_URL=http://127.0.0.1:7080
export WRAPLINK_BOOTSTRAP_ADMIN_EMAIL=admin@example.invalid WRAPLINK_BOOTSTRAP_ADMIN_PASSWORD="$POSTGRES_PASSWORD"
export WRAPLINK_CONTENT_SYNC=true EDGE_ID=lab-agent EDGE_REGION=test EDGE_ROUTE_USAGE_ENABLED=false
export NODE_ID=lab-dns NODE_REGION=test NODE_PUBLIC_IP=192.0.2.10 DNS_LISTEN=127.0.0.1:1053 API_LISTEN=127.0.0.1:8080 DNS_UPSTREAM=127.0.0.1:15353
export EDGE_PROXY_REGION=test EDGE_PROXY_NODE_ID=lab-proxy EDGE_PROXY_NETWORK_CONTROL_KEY="$POSTGRES_PASSWORD" EDGE_PROXY_DNS_ADDRESS=127.0.0.1:15353
export EDGE_PROXY_DEV_USERNAME=fixture EDGE_PROXY_DEV_PASSWORD="$POSTGRES_PASSWORD" EDGE_PROXY_POLICY_FILE=/tmp/rules
echo '[]' >/tmp/rules
trap 'for f in /tmp/*.log; do tail -6 "$f"; done' ERR
/lab/api -config /lab/backend.yml >/tmp/backend.log 2>&1 &
export SERVICE_PIDS="$SERVICE_PIDS $!"
/lab/check setup
/lab/dns-control -config /lab/dns-control.yaml >/tmp/dns.log 2>&1 &
export SERVICE_PIDS="$SERVICE_PIDS $!"
/lab/edge-proxy >/tmp/proxy.log 2>&1 &
export SERVICE_PIDS="$SERVICE_PIDS $!"
/lab/edge-agent -config /lab/edge-agent.yml >/tmp/agent.log 2>&1 &
export SERVICE_PIDS="$SERVICE_PIDS $!"
if [[ -x /lab/xray ]]; then
  umask 077
  cat >/tmp/profile.json <<EOF
{"inbounds":[{"listen":"127.0.0.1","port":10808,"protocol":"socks","settings":{"auth":"noauth","udp":true}}],"outbounds":[{"tag":"proxy","protocol":"socks","settings":{"servers":[{"address":"127.0.0.1","port":1080,"users":[{"user":"fixture","pass":"$POSTGRES_PASSWORD"}]}]}}],"routing":{"domainStrategy":"AsIs","rules":[]}}
EOF
  /lab/xray run -c /tmp/profile.json >/dev/null 2>&1 &
fi
/lab/check run
