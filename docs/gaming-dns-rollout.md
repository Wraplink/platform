# Gaming DNS staged upgrade

This procedure upgrades an existing production installation. Keep the same Compose project, environment, endpoint credentials, spool and journal volumes. Back up PostgreSQL and record active route generations, policy revision, outstanding reservations and usage queue depth. Avoid concurrent migrations. Use the approved merged commits in services/ on each relevant host. Updating Platform alone does not update those checkouts.

1. On the central host verify that services/backend/migrations/000138_gaming_dns.up.sql exists and the matching backend build is checked out. Run `bash scripts/deploy.sh prod --backend-only`. Compose waits for healthy PostgreSQL and successful completion of migrate up before starting Backend. This target retains mail dependencies. Stop on any migration or startup error. Confirm API readiness separately.
2. Check that schema_migrations reports version 138 or later with dirty false. Check the singleton in network_domain_policy_revision. New installations and existing rows default to selective. Migration 138 adds a constrained column and leaves policy and route rows intact. Do not change strategy directly in SQL.
3. Drain or isolate mixed-version traffic. On every SNI host run `bash scripts/deploy.sh edge`. Check accounting preflight, grant sync and fresh health reports. Older agents ignore the gate. New agents with old controllers reject dynamic connections even if cached DNS answers point at them.
4. Upgrade each controller with `bash scripts/deploy.sh dns`. Preserve DNS TLS settings. Check that node registration is enabled, policy revision matches Backend and each agent receives a fresh registered heartbeat. Check regional resolver health, active route assignments and both address families before returning traffic. Allow a policy refresh and heartbeat, then wait for observed DNS TTLs. Dynamic TTL is capped at ten seconds. Ordinary and managed records can live longer.
5. On the central host run `bash scripts/deploy.sh prod --web-only` only after Backend is healthy. Verify the setting in Admin → Config → Gaming DNS strategy. Check Selective with an unmatched name, direct TLS rejection, managed SNI, fixed IP and an active TCP/UDP route. Check quota settlement and session continuity. Test Hijack All in isolation and restore Selective. A strategy change can close dynamic sessions. See [the DNS Control acceptance guide](https://github.com/Wraplink/dns-control/blob/main/docs/gaming-strategy.md) for PS5 checks.

For rollback restore Selective and wait for convergence. Drain traffic before reverting incompatible controllers or agents. Revert Web before Backend. Leave the additive migration in place until no readers require it. Record the configured value before any approved down migration. Preserve reservations and journals. Do not remove volumes or reset route allocations.

After each central service recreation, check both its internal health and its public path through nginx. If nginx retains the old container address, validate its configuration and gracefully reload it with the same production Compose project and overlays. Do not interpret Compose startup alone as application readiness.

## Policy path and troubleshooting

Backend distributes gaming_dns_strategy with domain rules. DNS Control defaults to selective for a missing field and sends scoped policies plus the dynamic permission in registered heartbeats. The local Gaming dynamic capability alone grants no access. Security blocks and protection precede exact, wildcard and parent rules. Only unmatched Gaming names use the strategy. Developer and Proxy bypass that fallback.

For REFUSED check grants, subscription, quota and protection first. For SERVFAIL check policy freshness, resolver health and active lease generation. An empty address set can indicate a family mismatch. For a successful lookup followed by a timeout, verify the destination protocol. TLS SNI cannot carry arbitrary UDP or non-TLS TCP. Check DNS report backlog and usage reconciliation before drawing conclusions from absent telemetry.

## Investigate direct answers and timeouts

[DNS Control #71](https://github.com/Wraplink/dns-control/pull/71) addresses a reproduced leak. Delegated replies could retain unrelated addresses and service hints. A second defect made management reads show legacy allocations and agents while DNS used shared snapshots. Neither establishes the cause of a direct origin answer for the queried owner or packet loss. Capture evidence per node before attributing an incident to strategy.

Run from the affected authorized network. Set SERVER to one controller address and DOT_HOST to the certificate name. Record UTC time, server, transport, flags, RCODE, Answer, Authority, Additional and TTL. Avoid public recursive resolvers for private names.

```bash
date -u
for type in A AAAA HTTPS SVCB; do
  dig @"$SERVER" www.google.com "$type" +tries=1 +time=7
  dig @"$SERVER" www.google.com "$type" +tcp +tries=1 +time=7
done
kdig @"$SERVER" +tls +tls-ca +tls-hostname="$DOT_HOST" www.google.com A
```

On the controller use the existing Compose project. Compare the host mapping to the listener inside the container. A host query can arrive as a bridge address. A local exception can omit the client's connection mode. Neither proves external authorization. Never whitelist a bridge, trust forwarded headers or disable access checks for this test.

```bash
dc=(docker compose --env-file .env -f compose.yml -f compose.dns.yml)
cid=$("${dc[@]}" ps -q dns-control)
docker inspect --format '{{.Image}} {{json .NetworkSettings.Ports}}' "$cid"
pid=$(docker inspect --format '{{.State.Pid}}' "$cid")
dig @127.0.0.1 -p "${DNS_PORT:-53}" www.google.com A
sudo nsenter -t "$pid" -n dig @127.0.0.1 www.google.com A
sudo nsenter -t "$pid" -n dig @127.0.0.1 www.google.com AAAA +tcp
sudo timeout 20 tcpdump -ni any -c 20 "host $CLIENT_IP and (port 53 or port 853)"
```

Use actual published ports and the observed public source. Repeat the external query during capture. Compare ingress, container and egress with client results. An answer with no matching ingress suggests interception, caching or another node. Ingress without a reply requires listener, resolver latency and firewall checks. An outgoing edge answer differing from client reception warrants return-path and NAT investigation. Compare verified DoT against both port 53 transports. Limit captures to the test client and keep records private.

### Authenticated checks after upgrade

Set CLIENT_IP to the observed client IP. Use a protected curl config file referenced by AUTH_FILE containing the management bearer header for DNS_CONTROL_AGENT_TOKEN. Keep secrets out of shell arguments and logs. Run locally, without shell tracing.

```bash
api="http://127.0.0.1:${DNS_API_PORT:-8080}/api/v1"
for path in domains/sync-status leases agents; do
  curl -fsS --config "$AUTH_FILE" "$api/$path" | jq .
done
for type in A AAAA HTTPS SVCB; do
  jq -n --arg ip "$CLIENT_IP" --arg type "$type" '{ip:$ip,name:"www.google.com",type:$type}' |
    curl -fsS --config "$AUTH_FILE" --json @- "$api/dns/probe" | jq .
done
```

The probe simulates an entitled source and can advance resolver and lease rotation. It cannot test packet delivery. Compare policy revision, last success, mode, scope, strategy and allocation revision across nodes. Confirm the selected lease is active, unexpired and belongs to a fresh SNI agent. Index zero means the first configured resolver in the reported pool. Verify endpoint hostnames, TLS trust, reachability and the separate origin token. For HTTP 401 verify the credential for that exact API and header forwarding. For 403 inspect gateway ACLs, role permissions and source restrictions. The backend control key and per-agent credentials are distinct. The origin resolve endpoint intentionally returns ordinary addresses.

Expect an eligible edge for a positive managed A, an edge or empty AAAA for a v4-only pool, and empty HTTPS/SVCB. Check SOA and RCODE for negative replies. Compare an explicit Normal control and an unmatched Selective name. Check optional DNS reports by source and timestamp, accounting for spool delay. Validate SNI forwarding, quota and route state independently. Cached HTTP/3, console secure DNS and UDP traffic require separate checks. On a physical console verify sign-in, downloads, matchmaking, match completion and voice before accepting PSN or EA Sports FC compatibility.

### DNS-only patch and rollback

After approval on an existing migration 138 deployment, drain one node. Use a clean service checkout and an approved release SHA. Keep .env, certificates, Compose project and volumes intact. No migration or strategy change is needed. Record OLD_SHA outside the shell for rollback.

```bash
set -e
test -z "$(git -C services/dns-control status --porcelain)"
OLD_SHA=$(git -C services/dns-control rev-parse HEAD)
echo "$OLD_SHA"
git -C services/dns-control fetch origin main
git -C services/dns-control switch --detach "${APPROVED_SHA:?set approved release SHA}"
bash scripts/deploy.sh dns
```

The deploy script adds the DoT overlay when configured. Wait for fresh grants, policies, agents and allocations. Repeat wire checks and wait for cached TTLs before rotating nodes. If validation fails, isolate the node. Reverting can restore the leak. After rollback approval run the following and repeat checks before admitting traffic.

```bash
git -C services/dns-control switch --detach "${OLD_SHA:?restore recorded SHA}" &&
  bash scripts/deploy.sh dns
```
