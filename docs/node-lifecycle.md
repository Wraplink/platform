# Administrative node lifecycle

Use Admin → Network → Infrastructure for DNS and Edge Agent nodes. Proxy nodes also appear in Network → Proxy. Select Disable, verify the node ID, session and route impact, and enter an optional reason. Keep secrets, IP addresses and customer data out of the reason. Use Enable to return a node to service. Never remove a node for temporary maintenance.

## Interpreting status

* Enabled records administrative intent. Heartbeats update health only. An online node can be disabled.
* Online indicates a recent report. Offline indicates a stale or negative report. Unknown indicates missing telemetry. A degraded forwarding probe can affect a single protocol.
* Readiness depends on a matching configuration, credentials, listeners and fresh inventory. Eligibility also depends on capacity, protocol, regional policy, and the requesting session. A replacement indicator is an estimate for at least one capability, not a reservation.
* Sync unconfirmed means Backend has not seen the node acknowledge its latest change. A node acknowledgment does not prove every resolver or client has discarded cached answers.
* A warning in the acting administrator's notification feed means no ready alternative was detected. Check region, per-protocol health, capacity, registration and pending configuration. Add or enable an eligible replacement. Do not override session-only authorization.

## Upgrade and checks

1. Review all six PRs together. Merge the Backend contract and migration first, then DNS Control, Edge Agent and Edge Proxy, then Platform and Web. Keep administrative actions unused until the rollout is verified.
2. Back up PostgreSQL and rehearse restoration in isolation. Run `bash scripts/check-financial-release.sh /path/to/backend` and confirm the reviewed schema 152 manifest. Apply migrations in order from a clean schema using the existing migration runner. Check `SELECT version,dirty FROM schema_migrations` for 152 and false.
3. Roll Backend across all replicas. Upgrade all three network services before exposing the Web controls. Verify stable unique node IDs and authenticated control polls. Never mix old Backend writers with active restrictions.
4. No new environment variables. Retain the deployment's existing listener, heartbeat, entitlement and quota settings. For authoritative multi-controller operation enable WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED and WRAPLINK_SHARED_ALLOCATIONS_ENABLED following [edge affinity](edge-affinity.md). Verify [shared quota](bandwidth-accounting.md) before requiring it. DNS Control needs Backend registration, a control key and public DNS addresses. Standalone nodes without Backend connectivity cannot be centrally managed.
5. In staging, disable a spare online node. Check the status endpoint, audit row, zero new leases and ticket denial. Verify pending changes clear on the next successful application and subsequent poll. Check both IP families, SNI, TCP/UDP, proxy protocols and the last-node case before allowing production changes.

## Failure handling

A disabled edge loses leases and affinity. Existing route generations are fenced. Workers rebuild pending leases and select ready inventory. TCP streams cannot migrate in place. Clients must reconnect. Session-only proxy recovery waits for a registered same-region proxy with a configured endpoint and compatible listener. The new proxy must acknowledge the binding before use. Update manually configured proxy addresses. Health reporting continues. Healthy bindings are retained on enable.

DNS Control refreshes exclusions during registration. A disabled or stale controller returns SERVFAIL. Managed addresses on the exclusion list also fail closed, including explicit records and CNAME answers. Client and recursive resolver caches can retain prior answers through their TTL. Change manually configured resolver addresses or use an eligible secondary. Do not forward back to the disabled resolver.

Inspect recent changes without reading credentials or customer sessions.

```sql
SELECT kind,node_id,disabled,changed_at,applied_at,sessions,routes,allocations
FROM network_node_events ORDER BY seq DESC LIMIT 50;
SELECT region,protocol,count(*) FROM network_proxy_recovery GROUP BY region,protocol;
```

For stuck changes check node authentication, clock drift, TLS, control endpoint reachability and service versions. Polls retry automatically. Check active leases and confirmations independently. An offline node cannot acknowledge. Keep it isolated until it has synchronized. Recover missing capacity before user entitlements expire normally.

## Rollback

Hide the Web controls and pause changes. Prefer reverting Web alone. Before downgrading services, isolate restricted endpoints, drain recovery work, preserve the audit and take a fresh verified backup. Resolve restrictions explicitly under operator control. Migration 152 down refuses disabled DNS and edge nodes. Proxy flags survive in the pre-existing column. Stop new binaries, run one down migration to 151, verify the audit archive and inventory, then restore compatible services. Reapplying 152 creates a new audit stream. Never force the schema version or restore an old production dump over newer financial activity.

For a disposable Debian 13 lab, follow the [distributed staging procedure](stage-152.md).
