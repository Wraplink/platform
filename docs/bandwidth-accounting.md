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
test binary. Run the five cases sequentially on an isolated test host.

```sh
WRAPLINK_LAB_EDGE_MODE=gaming python3 scripts/shared-quota-lab/run.py
WRAPLINK_LAB_EDGE_MODE=developer python3 scripts/shared-quota-lab/run.py
WRAPLINK_LAB_IPV6=true WRAPLINK_LAB_EDGE_MODE=gaming python3 scripts/shared-quota-lab/run.py
WRAPLINK_LAB_IPV6=true WRAPLINK_LAB_EDGE_MODE=developer python3 scripts/shared-quota-lab/run.py
python3 scripts/shared-quota-lab/run.py
```

The first four disable Proxy, use a test origin for dynamic Gaming resolution
or an explicit Developer mapping, echo the ClientHello and compare both
directions to PostgreSQL. Replaying settlements must leave usage and activity unchanged. IPv6 tests skip the IPv4 legacy drain. The lab injects grants and leases directly and
does not exercise production DNS. The combined run checks concurrent Proxy
and edge consumption, restart recovery, rollback and lost counter fencing.
