# Investigating Canadian CONNECT failures

## What the tests established

The old proxy returned HTTP 503 with one authorized CONNECT when the edge session timestamp led the backend by 100 ms. The backend rejected a future connected_at before SQL, returned 409, and Window.Start removed the local registration. Run settled the reservation with zero bytes. PostgreSQL also requires last_activity_at >= connected_at. Backend PR 141 bounds the accepted lead to two seconds and preserves timestamp order on insert and duplicate reports. It does not extend tickets or subscriptions. Monitor NTP independently.

The same symptom can follow a failed reservation, registry error, report timeout or rejection. Activation occurs on first payload after CONNECT success. An unused reservation alone cannot identify a failed handshake. The Canadian incident remains unattributed until correlated with diagnostics. Missing sessions can also reflect retention. The database deadlock count is cumulative.

CONNECT returns 502 on destination dial failure before reservation. In the resolver regression a valid A record was lost when AAAA returned SERVFAIL. Edge PR 8 retains validated alternatives on temporary family failure, still rejects denied aliases and mixed forbidden addresses, and splits the TCP deadline among candidates. Test both families from Canada. The controlled echo test does not measure PlayStation reachability. Plain HTTP forwarding can also produce 502 after connecting.

The original edge burst bucket returned 60 successes and 40 HTTP 429s for 100 simultaneous requests. The new burst is 100 with unchanged refill of 10 per second. Buckets are shared with SOCKS and may already be depleted. Backend authentication has a separate shared 600/minute limit. The checked-in Nginx configuration has no limit_req directive. Verify deployed overrides. Backend calls use Go's shared default transport with a five-second timeout. Ticket use and rotation are serialized. Reservations lock subscriptions and use idempotent request IDs. Session reports use a single statement keyed by node and tunnel with credential, IP, subscription and counter checks. No evidence currently implicates a deadlock or pool exhaustion.

## Reproduce locally

Use sibling backend, edge-proxy and platform checkouts with the candidate changes, Go 1.26, Docker and OpenSSL. Each invocation starts a disposable PostgreSQL 17 container with a random password, loopback-only random port and temporary storage. It applies the backend migrations inside that container and ignores inherited database URLs. The runner makes temporary source copies and a Go workspace. The bridge exposes the actual internal implementations only in that workspace.

```bash
# From platform
bash scripts/proxy-lifecycle/run.sh
GOFLAGS=-race TEST_PARTIAL_DNS=1 TEST_EDGE_SKEW_MS=100 bash scripts/proxy-lifecycle/run.sh
```

The test substitutes the TCP peer address at Accept and routes six hostnames to local echo. TEST_PARTIAL_DNS=1 sends real edge resolver queries to a local UDP DNS fixture returning an A address and AAAA SERVFAIL. The socket always goes to echo. On backend f3d686e and edge 1c1ce00, the DNS fault alone yielded HTTP 502 and the clock fault alone yielded 503 on the first CONNECT. Both together passed with the candidate changes. TLS protects the real Backend handlers. The two users use separate nodes and plans in successive runs. Each burst starts with a fresh limiter. A barrier holds connections open until SQL verifies the online count. Each plan passed 1, 5, 10, 15, 20, 50 and 100 requests, with 372736 bytes in all three accounting totals. With delayed reporting, accelerated ticket renewal, rollover, owner disconnect and spool replay, each plan reached 4634624 bytes. Nineteen empty tunnels and one injected report outage settled unused. Three injected settlement failures exhausted close retries. The first recovery replay applied the pending record. A second replay left totals unchanged. These checks cover isolated failure scenarios. They do not measure sustained capacity through deployed ingress.

## Clock offset and reporting latency

Run `TEST_CLOCK_MATRIX=1 bash scripts/proxy-lifecycle/run.sh` with the same sibling checkouts. Each cell starts one IP-authorized CONNECT on the unlimited plan. Only the edge-generated ConnectedAt field shifts. The lab adds a delay before the real report handler runs. An old checkout should fail the regression. The runner continues across cells and exits nonzero if any failed.

| Edge time minus backend time | 0 ms added | 60 ms | 95 ms | 125 ms |
| --- | --- | --- | --- | --- |
| −100, −84.655, −80 or 0 ms | 200 | 200 | 200 | 200 |
| +80 or +84.655 ms | 503 | 503 | 200 | 200 |
| +100 ms | 503 | 503 | 503 | 200 |

These are single observations on backend f3d686e and edge 1c1ce00. Scheduling and transport add time beyond the injected delay. All seven failures had session HTTP 409, zero usage and zero open reservations. The candidate passed all 28 cases with 1024 bytes each way. A delay is a diagnostic control only. Do not delay production requests to compensate for clock differences.

Window.Start stamps the session after receiving the reservation. The original handler rejected ConnectedAt later than backend time at validation. A lead larger than elapsed time from stamping to validation can therefore reject a faster report and accept a slower one. Time spent authorizing, dialing and reserving precedes the stamp. Neither the reservation creation timestamp nor an authorization issuance timestamp is compared to ConnectedAt. PostgreSQL separately enforces activity ordering against its own clock. Repeat reports require exactly the original connection time. Expiry checks still use real deadlines and remain independent of this timestamp tolerance.

An NTP offset estimates a host's difference from a reference. It does not measure the relative proxy/backend offset or the one-way report delay. Collect synchronized samples from both hosts and check the database clock. Historical confirmation requires incident-time report responses and clock evidence. A subsequent NTP correction cannot establish the historical cause. The last report timestamp may describe a later update or closure.

## Read-only production checks

Run on the Canadian proxy and backend hosts. Compare NTP offsets, including archived offsets at the incident time if available.

```bash
date -u --iso-8601=ns
timedatectl show -p NTPSynchronized
chronyc tracking 2>/dev/null | grep -E 'System time|Last offset|RMS offset'
```

From the production Platform checkout on the backend host, use the SQL file from this PR. No secrets or raw request bodies are needed.

```bash
prod=(docker compose -f compose.yml -f compose.prod.yml)
"${prod[@]}" exec -T postgres sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < scripts/proxy-lifecycle/diagnose.sql
"${prod[@]}" exec -T nginx nginx -T 2>&1 | grep -E '^[[:space:]]*limit_req(_zone|_status)?[[:space:]]'
"${prod[@]}" logs --since 2026-12-12T05:46:10Z --until 2026-12-12T05:46:20Z postgres | grep -Eo 'deadlock detected|network_sessions_activity_order|could not serialize access' | sort | uniq -c
```

On the Canadian node with the existing Compose project name exported, inspect only the specific settings below. Use the same Compose project throughout. On a standalone installation use its container ID instead.

```bash
ca=(docker compose -p "${EDGE_PROXY_PROJECT_NAME:-wraplink-proxy}" -f compose.proxy.yml)
cid=$("${ca[@]}" ps -q edge-proxy)
docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$cid" | grep -E '^EDGE_PROXY_(NODE_ID|REGION|DNS_ADDRESS|SOCKS5_UDP_ENABLED)='
pid=$(docker inspect -f '{{.State.Pid}}' "$cid")
sudo nsenter -t "$pid" -n ip -6 route show default
# After installing the candidate, sample before and after the PS5 burst
sudo nsenter -t "$pid" -n curl -fsS http://127.0.0.1:8090/metrics
docker logs --since 10m "$cid" 2>&1 | grep 'proxy operation failed'
```

To compare DNS families, use the configured origin from the previous command in the Canadian container network namespace. Set DNS_IP and DNS_PORT to the address and port separately. This query does not send proxy credentials.

```bash
for host in ps5.np.playstation.net home.rnps.dl.playstation.net image.api.np.km.playstation.net fuk01.ps5.update.playstation.net envelope2.np.dl.playstation.net control-center.rnps.dl.playstation.net; do
  for family in A AAAA; do
    sudo nsenter -t "$pid" -n dig @"${DNS_IP:?}" -p "${DNS_PORT:?}" "$host" "$family" +time=2 +tries=1 +noall +comments +answer +stats
  done
done
```

Correlate connect_start with backend_sessions_report, backend_usage_reserve, registry and spool by correlation_id. Check dns_a, dns_aaaa, dial_ipv4, dial_ipv6 and upstream independently. A recovered DNS failure does not imply 502. Logs sample one event per operation and category per second. JSON counters are cumulative since process start. Divide duration_us_total deltas by count deltas for mean latency. Metrics are only served on a loopback-bound health listener. Keep this listener private. The workflow pins the backend and edge revisions for reproducibility. Update both pins when validating new service revisions.

A transient failed attempt increments backend_usage_settle_failures. Exhausting the close budget increments settlement_retries_exhausted_count. The replay_pending category means a finalized record was persisted for automatic replay. For inspect_spool, verify disk health and compare the durable record with the backend receipt. The settlement_manual_reconciliation_count counter flags uncertain socket writes or interrupted write recovery. Preserve pending intents until reviewed. Never infer zero consumption from a failed response.

## Deployment after explicit approval only

These commands assume Platform Compose, approved source revisions and clean service checkouts. Drain active traffic first. Record previous revisions and image IDs. Preserve the existing environment, TLS files and accounting volume. No schema change is needed on migration 129. On the backend host from the Platform root:

```bash
set -eu
prod=(docker compose -f compose.yml -f compose.prod.yml)
old_backend=$(git -C services/backend rev-parse HEAD)
echo "$old_backend"
git -C services/backend fetch origin main
git -C services/backend switch --detach "${APPROVED_BACKEND_SHA:?}"
"${prod[@]}" up -d --no-deps --build --wait backend
curl -fsS http://127.0.0.1:7080/health/live
```

On Canada only, with the existing project and source directory. Verify the previously inspected environment and preserve the existing SOCKS TCP setting. Do not run these commands on Europe.

```bash
set -eu
ca=(docker compose -p "${EDGE_PROXY_PROJECT_NAME:-wraplink-proxy}" -f compose.proxy.yml)
cid=$("${ca[@]}" ps -q edge-proxy)
docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$cid" | grep -qx EDGE_PROXY_NODE_ID=proxy-ca-01
src=${EDGE_PROXY_SOURCE:-./services/edge-proxy}
old_edge=$(git -C "$src" rev-parse HEAD)
echo "$old_edge"
git -C "$src" fetch origin main
git -C "$src" switch --detach "${APPROVED_EDGE_SHA:?}"
export EDGE_PROXY_SOURCE="$src" EDGE_PROXY_SOCKS5_UDP_ENABLED=false
bash scripts/deploy.sh proxy --http
"${ca[@]}" exec -T edge-proxy /edge-proxy healthcheck ready
```

Repeat the real PS5 burst, verify payload, reports, measured bytes, empty reservations and owner/admin disconnect. Stop on unexpected 502/503, incorrect charges, replay backlog or failed readiness. Hold Europe until Canadian acceptance and separate approval.

For rollback after draining, restore Canada first and then the backend if needed. Run each block in its original host shell with the recorded revisions. Never delete volumes.

```bash
git -C "$src" switch --detach "${old_edge:?}"
bash scripts/deploy.sh proxy --http
"${ca[@]}" exec -T edge-proxy /edge-proxy healthcheck ready
```

```bash
git -C services/backend switch --detach "${old_backend:?}"
"${prod[@]}" up -d --no-deps --build --wait backend
curl -fsS http://127.0.0.1:7080/health/live
```
