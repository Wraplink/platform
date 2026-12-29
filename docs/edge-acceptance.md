# Affinity release evidence and acceptance

## Source and database gates

For the actual upgrade use the [combined maintenance decision](edge-release.md#choose-one-maintenance-procedure) and the restricted backup, sanitization, per-version checks and rollback rehearsal in [financial-rehearsal.md](financial-rehearsal.md). The short example below is for a synthetic fixture or an already sanitized lab source only. Never transfer raw customer data into an ordinary test environment.

The reviewed Backend release 54f3ffe includes Factory Reset at 139, Finance #159 at 140–147, Crypto #161 at 148 and affinity #162 at 149. The combined release passed the checksum preflight. Both source integration orders produced tree be2bfa67fb81a8aa2b9d878dbd546ad47eba96b2. Database execution always follows increasing version order. Installing the schema does not authorize payment or affinity activation.

Compare the actual release artifact against the reviewed inventory. Never install 149 while missing 140–148. A version ledger cannot fill those gaps later. For a restored copy at 147, verify 148 then 149 and rehearse rollback on synthetic, unused data only. Never run financial down scripts against retained records.

Use a secure operator host with PostgreSQL 17 tools, protected libpq service definitions for source and an empty isolated restore database, and encrypted backup storage. Never use a shared database as the restore target. Run in Bash after authorization. Save the deployed SQL hashes separately from the release manifest.

```bash
set -euo pipefail
umask 077
: "${BACKUP_DIR:?}" "${DEPLOYED_BACKEND:?}" "${RELEASE_BACKEND:?}"
cd "$RELEASE_BACKEND"
bash scripts/check-edge-release.sh
(cd "$DEPLOYED_BACKEND"; sha256sum migrations/*.sql) > "$BACKUP_DIR/deployed.sha256"
sha256sum --quiet -c "$BACKUP_DIR/deployed.sha256"
export PGSERVICE=affinity_sanitized_source
psql -X -v ON_ERROR_STOP=1 -c 'TABLE schema_migrations'
dump="$BACKUP_DIR/pre-affinity-$(date -u +%Y%m%dT%H%M%SZ).dump"
pg_dump -Fc -f "$dump"
sha256sum "$dump" > "$dump.sha256"
sha256sum -c "$dump.sha256"
pg_restore --list "$dump" > "$dump.toc"
export PGSERVICE=affinity_empty_restore
test "$(psql -XAtc "select count(*) from pg_tables where schemaname='public'")" = 0
pg_restore --exit-on-error --no-owner --no-acl -d "service=$PGSERVICE" "$dump"
psql -X -c 'TABLE schema_migrations'
```

Stop on dirty state, an unexpected version, missing Factory Reset at 139, mismatched hashes or incomplete backup. Verify roles, extensions, tablespaces, WAL retention, recovery point and journal offsets separately. Use the same pinned migrate v4.18.3 binary as the deployment image on an isolated restore. Supply a disposable socket URL for this restore only. Check database identity before running.

```bash
: "${RESTORE_URL:?isolated restore only}"
psql -X "$RESTORE_URL" -c 'select current_database(),inet_server_addr(),version,dirty from schema_migrations'
migrate -path migrations -database "$RESTORE_URL" up
psql -X "$RESTORE_URL" -c "SELECT version,dirty,edge_settings->>'enabled' FROM schema_migrations CROSS JOIN network_domain_policy_revision"
```

Expect 149, false, false for the first upgrade. For rollback rehearsal on a disposable synthetic fixture only, run `migrate -path migrations -database "$RESTORE_URL" down 1`, verify 148 clean, then repeat up. Financial down migrations can refuse to discard audited or settled data. Never force the ledger. On a production incident disable affinity, wait for all snapshots and DNS TTLs, revert applications in the [runbook order](edge-affinity.md#rollback) and retain schema and volumes. For disaster recovery restore into a separate cluster, reconcile payments, holds, usage and WAL to an approved point, validate, and obtain separate cutover approval. Never overwrite a live ledger with this dump.

## Approved clients only
See [release checklist and automated scenarios](edge-release.md) for the acceptance runner, monitoring limits and rollback commands.

Run from the Platform root. No production or shared-pool changes are authorized by this guide. Provision an isolated pool, two controllers, two dual-stack agents with matching active leases, a dedicated test grant, and a controlled origin. Use Python 3, dig, curl and jq. Disable unrelated browser Secure DNS for this test profile. Record UTC, client ISP/ASN, mode, resolver addresses, policy revision, expected grant, inventory and TTL. Use a protected evidence directory. Redact credentials, addresses and account identifiers before sharing.

Set DNS1 and DNS2 to the actual controller IPs, EDGE to the expected agent ID from the grant binding, and INVENTORY to a local JSON file mapping exact agent IDs to all their listener addresses, e.g. `{"a":["192.0.2.1","2001:db8::1"],"b":["192.0.2.2","2001:db8::2"]}`. Use only names routed to this pool. Obtain PSN_HOST, FC_HOST and VIDEO_HOST from current client traffic, since regional CDN names vary.

```bash
set -eo pipefail
: "${DNS1:?}" "${DNS2:?}" "${EDGE:?}" "${INVENTORY:?}"
probe() {
  python3 scripts/affinity/probe.py --dns "$DNS1" "$DNS2" --inventory "$INVENTORY" --expect "$EDGE" "$@"
}
probe --names www.youtube.com i.ytimg.com www.google.com "${VIDEO_HOST:?}" --https --after-ttl | tee video.log
probe --names "${PSN_HOST:?}" "${FC_HOST:?}" --https --after-ttl | tee console.log
probe --names "${DEV_HOST:?}" --https --after-ttl | tee developer.log
```

Repeat on Gaming Selective, Gaming Hijack All and Developer with the appropriate allowed names and fresh grants. Query IPv4 and IPv6 controller addresses separately. DNS transport and answer family are independent. For an agent with no v6 listener add `--v4-only` and require empty AAAA NOERROR. On IPv4-only clients omit HTTPS for unreachable IPv6 targets and test v6 separately. All managed answers must belong to EDGE on TCP and UDP both before and after TTL. HTTPS pins each IP while validating TLS with the original hostname. Review status codes against a direct baseline, including expected login redirects or HEAD refusals. A handshake alone cannot establish playback or game success.

For first placement use a fresh grant, run the concurrent probe, then compare the logged responses with the following read-only query. If the expected agent was unknown, validate against the actual binding and repeat. Run on an authorized read-only host.

```bash
PGSERVICE=wraplink_readonly psql -X -v grant_id="${GRANT_ID:?}" <<'SQL'
SELECT e.status,e.last_activity_at,a.scope,a.agent_id,a.switches,a.selected_at
FROM network_entitlements e LEFT JOIN network_edge_affinity a ON a.entitlement_id=e.id
WHERE e.id=:'grant_id'::uuid;
SQL
```

## Application, resolver and transport checks

- Sign into Google and YouTube with test accounts. Start two streams, seek and change resolution. Compare actual video requests, agent ingress and origin egress. Verify unrelated normal, blocked, explicit IP and Full Route rules separately against their own policy.
- On the test console sign into PSN and EA FC, check NAT, matchmaking, voice and a full private match. Correlate per-flow TCP and UDP bytes at both ends. DNS over UDP alone says nothing about game UDP. For a controlled UDP echo service routed by the test policy run the following from the client. Repeat with the IPv6 address. Require an exact echo and the expected source at the server.
- For Proxy use HTTP, HTTPS and socks5h URLs without user information. Confirm denial before Connect, then select the node and wait for Connected from the same public IP. Include the correct CA. The controlled HTTPS endpoint must report the expected egress IP. Disconnect and require denial, including with obsolete credentials. Verify no proxy bypass. Proxy egress can differ from SNI.
- From each agent query the configured upstream directly and test both egress families. Compare the ISP recursive cache only for names that resolver is authorized to see. A public resolver may legitimately return origin addresses. Never send private names to it.

```bash
python3 - "${ECHO_IP:?}" "${ECHO_PORT:?}" <<'PY'
import os, socket, sys
family, kind, proto, _, dest = socket.getaddrinfo(sys.argv[1], int(sys.argv[2]), type=socket.SOCK_DGRAM)[0]
with socket.socket(family, kind, proto) as s:
    s.settimeout(5)
    s.connect(dest)
    data = os.urandom(24)
    s.send(data)
    if s.recv(100) != data:
        raise SystemExit("UDP echo mismatch")
PY
for config in http.conf https.conf socks5h.conf; do
  curl -q --config "$config" --noproxy '' --max-time 15 -fsS "${EGRESS_URL:?}"
done
for rr in A AAAA; do dig @"${UPSTREAM:?}" "$DEV_HOST" "$rr" +time=3 +tries=1; done
for family in -4 -6; do curl -q --noproxy '*' "$family" -fsS --max-time 15 "$EGRESS_URL"; done
for delay in 0 2 "${TTL_PLUS_ONE:?}"; do
  sleep "$delay"
  for rr in A AAAA; do dig @"${CACHE_DNS:?}" "$DEV_HOST" "$rr" +noall +answer +comments; done
done
```

Repeat on two ISPs and a mobile network. Compare TTL countdown, CNAME chain, HTTPS/SVCB, NAT and TLS failures with controller logs. Compare a warm browser with a fresh test profile. Document any stale answers beyond TTL and whether the same requests reached the intended agent.

## Lifecycle rehearsal on dedicated staging only

1. Record Admin → Config → Edge failover and Edge selection settings. Use Session, automatic replacement, timeout 10 seconds, one missed window, recovery 3, cooldown 10 seconds and one replacement. Do not change global settings on shared infrastructure.
2. Start a long transfer through the original edge using `curl -q --noproxy '*' --resolve "$DEV_HOST:443:$EDGE_V4" --limit-rate 64k --max-time 180 -o /dev/null -v "https://$DEV_HOST/large-test-file"`. Add the original ID to drain. Recheck the existing binding and a second fresh grant. Only the new one must avoid that agent. Remove drain.
3. Only on an isolated staging host with no other clients, inspect `docker compose -p affinity-lab -f compose.edge.yml ps`. Confirm the project and agent ID. Run `docker compose -p affinity-lab -f compose.edge.yml stop edge-agent`. Expect the existing transfer to fail or time out. A connection cannot move midstream. Repeat the probe with EDGE set to the surviving agent after health and cache convergence. Require one switch and successful reconnect.
4. Immediately restore with `docker compose -p affinity-lab -f compose.edge.yml start edge-agent`, including on test failure. Observe three consecutive health reports before new assignment eligibility. Verify no automatic failback. In this dedicated pool only, repeat loss on the replacement and expect fail-closed after the budget, then restore it. Check counters, journal replay and quota totals.
5. Stop all test traffic for the configured inactivity window plus cleanup and snapshot intervals. Check the grant and retry lookup. Require no authorized edge answer. Reconnect, verify a new grant, revoke just that grant via the administrator disconnect control, wait for sync and verify binding removal and denied forwarding. Restore test access only if authorized.
6. Restore saved settings through Admin Config, clear test drains, verify both nodes healthy and switch affinity off. Stop on cross-user leakage, split assignments, stale authorization, unexpected origin disclosure or accounting drift. Preserve sanitized evidence. Do not simulate failures in production.
