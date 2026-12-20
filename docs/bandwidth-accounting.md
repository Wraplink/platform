# Gaming and Developer traffic accounting

The edge previously could start without a journal or route reporting, and
Backend registered the shared edge routes only alongside Proxy. A successful
connection alone provides no evidence of metering. Agent session snapshots
supply activity, not billable bytes.

## Rolling upgrade

1. Apply migrations through 131 and deploy the updated Backend. No new schema
   change is needed. Leave central strict enforcement off during the drain.
   Enable network sessions and shared allocations on the control plane.
   Provision individual session agent credentials. Proxy can remain disabled.
2. Upgrade DNS Control and agents. Drain each old edge and its legacy queue
   before replacing it. Preserve its volume and identity. Use an HTTPS Backend,
   WRAPLINK_SESSION_AGENT_TOKEN, NETWORK_CONTROL_KEY (platform maps this from
   NETWORK_CONTROL_SYNC_KEY), WRAPLINK_SHARED_ALLOCATIONS_ENABLED=true and
   WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA=true on each upgraded edge. Keep
   EDGE_ROUTE_USAGE_ENABLED=false and local_output_dnat false. Configure real
   listeners, capacities and dedicated route IPs. The sample config has SNI
   disabled and zero route capacity. Persist /var/lib/edge-agent/usage.
3. Check both shared flags for the services each node runs. Verify accounting
   before enabling WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA on central Backend and
   DNS Control. Central strict enforcement rejects legacy reports and allocation
   polls. Do not mix legacy edges with strict quota enforcement. Deploy Web.
4. To roll back, drain traffic, settle outstanding reservations and remove
   central strict enforcement before reverting agents. Keep journals, credentials
   and subscription history. Never reset usage or release ambiguous holds by hand.

## Production checks

Run the following on an edge after a controlled transfer.

```sh
docker compose -f compose.edge.yml logs --since 10m edge-agent | grep -E 'accounting|allowance|usage delivery'
docker compose -f compose.edge.yml exec -T edge-agent sh -c 'find /var/lib/edge-agent/usage -type f | wc -l'
```

The file count includes checkpoints. Check for persistent growth. In psql set
the variable sub to the test subscription UUID and compare before and after.

```sql
SELECT used_bytes, unlimited_bandwidth,
 CASE WHEN NOT unlimited_bandwidth THEN greatest(0,data_limit_bytes-used_bytes) END AS remaining
FROM user_subscriptions WHERE id=:'sub';
SELECT source,sum(upload_bytes),sum(download_bytes),max(reported_at)
FROM traffic_usage_reports WHERE subscription_id=:'sub'
GROUP BY source;
SELECT split_part(node_id,':',1) AS service,count(*) AS pending,
 count(*) FILTER (WHERE expires_at<now() AND activated) AS expired_activated
FROM proxy_usage_reservations WHERE subscription_id=:'sub' AND settled_at IS NULL
GROUP BY 1;
```

Compare deltas after settlement. SNI counts successful stream writes including
ClientHello. Full Route counts forwarded IP bytes including headers in both
directions. Direct DNS bypass traffic contributes zero. Unlimited plans still
accumulate usage. A journal retry may repeat an acknowledgement in logs.
Use the database for totals. Lost counters and uncertain writes stay reserved
until audited reconciliation.

## Isolated regression

Use the shared quota lab setup in docs/edge-proxy.md with the updated agent
test binary. Run the six cases sequentially on an isolated test host.

```sh
WRAPLINK_LAB_EDGE_MODE=gaming python3 scripts/shared-quota-lab/run.py
WRAPLINK_LAB_EDGE_MODE=developer python3 scripts/shared-quota-lab/run.py
WRAPLINK_LAB_IPV6=true WRAPLINK_LAB_EDGE_MODE=gaming python3 scripts/shared-quota-lab/run.py
WRAPLINK_LAB_IPV6=true WRAPLINK_LAB_EDGE_MODE=developer python3 scripts/shared-quota-lab/run.py
python3 scripts/shared-quota-lab/run.py
WRAPLINK_LAB_PLAIN_SOCKS5=true python3 scripts/shared-quota-lab/run.py
```

The first four disable Proxy, use a test origin for dynamic Gaming resolution
or an explicit Developer mapping, echo the ClientHello and compare both
directions to PostgreSQL. Replaying settlements must leave usage and activity unchanged. IPv6 tests skip the IPv4 legacy drain. Client namespaces query the DNS Control handler over UDP. The handler
fetches Backend policy, entitlement and shared allocation snapshots. Normal
answers bypass accounting. Developer and Gaming both resolve the TCP/UDP route through DNS.
Gaming first verifies that the default Selective strategy returns the direct
address for an unmatched name. It then changes the disposable database to
Hijack All and refreshes the snapshot. Only the unmatched address changes
to dynamic SNI. The route and Normal answers stay fixed. Use migration
000138 and the service versions pinned in the shared-quota workflow. The harness supplies upstream answers,
agent diagnostics, grants, test origins and active leases. It requires the
dns-control checkout alongside the other repos. The combined run checks concurrent Proxy
and edge consumption, restart recovery, rollback and lost counter fencing.
Both combined runs verify the customer usage endpoint and compare HTTP upload
and download wire bytes with settled usage after a Backend settlement outage
and Proxy process restart. The plaintext SOCKS5 case also checks UDP payload
bytes in both directions. Plaintext credential options are enabled only inside
the lab. Proxy's admin node page shows settled directional bytes separately
from the count of active sessions after deploying the updated Backend.

## Operator sequence

Use reviewed releases in services/backend, services/dns-control, services/edge-agent
and services/web. Record prior revisions, save the existing environment privately
and take a database backup. Keep the Compose project name and volumes unchanged.
Only run init-env.sh on brand new hosts. Never copy a central .env onto an edge.

```sh
umask 077
cp -p .env ".env.before-accounting.$(date +%s)"
docker compose -f compose.yml -f compose.prod.yml config --format json | python3 scripts/check-accounting.py
```

1. On central hosts enable network sessions, Backend agent snapshots and shared
   allocations, keep central strict false. Retain the matching control and
   legacy ingest secrets. If migrating from independent allocations, fence
   traffic and drain the old allocation inventory first. Use the existing
   DNS and Web versions until their respective steps. From the platform root
   run `bash scripts/deploy.sh prod` (includes migration) then
   `bash scripts/deploy.sh dns`. Prod also refreshes DNS when DoT is enabled.
   Verify schema version >= 131 and clean status, fresh agent health and
   allocation snapshots before continuing. Proxy requires no change.
2. Keep existing session credentials. For a registered agent missing one,
   generate a unique secret on its host with
   `umask 077 && openssl rand -hex 32 | tr -d '\n' > agent-session-token`
   in a new private directory. Use `sha256sum agent-session-token` and
   supply only the digest and registered ID to psql as digest and agent.
   Transfer the plaintext through the edge secret manager only.
   An existing row requires checking its enabled status and credential,
   never silently overwriting it.

```sql
SELECT version,dirty FROM schema_migrations;
INSERT INTO network_session_agent_credentials(agent_id,token_sha256,enabled)
SELECT id,decode(:'digest','hex'),true FROM network_agent_health
WHERE id=:'agent' AND length(:'digest')=64
ON CONFLICT(agent_id) DO NOTHING;
SELECT agent_id,enabled,token_sha256=decode(:'digest','hex') AS matches
FROM network_session_agent_credentials WHERE agent_id=:'agent';
```

3. One host at a time, withdraw it from selection, fence existing clients,
   wait for traffic to stop and verify legacy delivery. Keep its agent ID and
   outbox. Compare [settings](environment-variables.md#accounting-rollout)
   with existing values. Set shared allocations and strict true, individual
   token, URLs, registration and control secrets. Disable legacy reporting.
   Keep the existing listener YAML or select the metered template explicitly.
   Configure dedicated assigned addresses and actual capacities. Do not
   advertise zero-capacity or loopback fixtures. Confirm the following before
   bringing the host back into selection.

```sh
docker compose -f compose.edge.yml config --format json | python3 scripts/check-accounting.py
docker compose -f compose.edge.yml build edge-agent
docker compose -f compose.edge.yml run --rm --no-deps edge-agent -check-accounting
bash scripts/deploy.sh edge
docker compose -f compose.edge.yml logs --since 5m edge-agent
```

4. Verify the accounting startup line, current agent heartbeat, successful
   allocation polls and measured canary deltas. Only after every active edge
   is upgraded and legacy reports drained, set central strict true and repeat
   prod then dns. Install the reviewed Web release last with
   `docker compose -f compose.yml -f compose.prod.yml up -d --build --no-deps web`.
   Confirm both customer pages refresh. Keep existing Proxy flags and tokens.
5. Rollback under an ingress fence. Pin previous Web and use the same Web
   command. Keep new Backend running for settlement. Turn off central strict,
   repeat prod and dns, then restore one drained edge at a time using the
   prior reviewed source and saved settings with `bash scripts/deploy.sh edge`.
   Reopen only when legacy counters and delivery are verified. If legacy
   accounting is unavailable keep traffic fenced. Preserve new Backend for
   outstanding holds. Revert it last only after all reporters are compatible,
   using prod with the prior source. Never downgrade schema or remove volumes.

## Retained reservations

Backend checks every minute. Either threshold logs a warning and enqueues a
deduplicated Slack alert every 15 minutes while overdue. Monitor scanner
errors, repeated alerts, agent heartbeats and delivery failures. An expired
activated hold stays reserved. Check the original boot, journal, kernel and
independent directional evidence. Stop the affected path before intervention.
A missing counter or timed-out write proves neither zero nor full use.

Use an authenticated admin curl configuration file with mode 0600, including
the session and required origin headers. Network monitoring grants read access.
Follow next with ?after=UUID until empty. Network management is required for
the second command. Submit only independently verified final bytes with a
ticket and evidence reference. Leave unknown amounts unresolved and escalated.

```sh
curl -fsS -K "$ADMIN_CURL" "$API/api/v1/admin/network/usage/holds"
jq -n --arg id "$HOLD" --argjson upload_bytes "$UP" --argjson download_bytes "$DOWN" --arg evidence "$TICKET" \
  '{id:$id,upload_bytes:$upload_bytes,download_bytes:$download_bytes,evidence:$evidence}' |
  curl -fsS -K "$ADMIN_CURL" -H 'Content-Type: application/json' --data-binary @- "$API/api/v1/admin/network/usage/reconcile"
```

Expect 204. An identical retry cannot apply usage twice. Investigate 409
against the stored receipt. Verify the agent consumes the receipt and recovers.

```sql
SELECT id,node_id,reserved_bytes,activated,expires_at,settled_at,
 upload_bytes,download_bytes,reconciled_by,reconciliation_evidence
FROM proxy_usage_reservations WHERE subscription_id=:'sub'
ORDER BY created_at DESC LIMIT 50;
SELECT node_id,count(*),min(expires_at) FROM proxy_usage_reservations
WHERE activated AND settled_at IS NULL AND expires_at<=now() GROUP BY node_id;
```
