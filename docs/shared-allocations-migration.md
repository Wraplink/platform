# Shared allocation migration (experimental)

Do not enable in production until all four repositories pass integration tests, including full-route activation and withdrawal.

## Prerequisites

- Upgrade backend, DNS-control and every edge-agent to compatible revisions with the feature disabled.
- Back up PostgreSQL and verify migration 000104 is applied.
- Provision individual backend agent credentials (WRAPLINK_SESSION_AGENT_TOKEN); verify backend health registration and HTTPS access from each edge.
- Verify DNS nodes can access the authenticated backend allocation snapshot endpoint.
- Schedule a maintenance window: legacy lease IDs are not imported, and provisioning will interrupt existing connections.

## Standalone deployments

The standalone DNS-control and edge-agent Compose files load .env.local through env_file. Set the shared allocation flag in that file on each standalone host; exporting it in the shell alone does not override the container env_file.

Before enabling the feature, verify the effective container environment without printing credentials:

```sh
docker compose --env-file .env.local exec dns-control printenv WRAPLINK_SHARED_ALLOCATIONS_ENABLED WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED
docker compose --env-file .env.local exec edge-agent printenv WRAPLINK_SHARED_ALLOCATIONS_ENABLED
```

Run only the command appropriate to the host, using its usual Compose overlays (including the DoT overlay where deployed). Recreate the service after editing its environment file.

## Coordinated cutover

1. Drain client traffic and stop all edge agents. Verify old dataplane rules are removed using the supported deployment cleanup procedure; do not flush unrelated firewall tables.
2. Enable WRAPLINK_SHARED_ALLOCATIONS_ENABLED=true on backend and recreate the backend service. Verify the reconciliation worker and snapshot endpoint.
3. Enable WRAPLINK_SHARED_ALLOCATIONS_ENABLED=true and WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED=true on every DNS controller; recreate them. Managed DNS answers may fail until leases are active.
4. Enable WRAPLINK_SHARED_ALLOCATIONS_ENABLED=true on every edge agent and recreate them with valid individual credentials. Never mix legacy and shared allocators for the same traffic.
5. Verify backend allocations become active and both DNS controllers return eligible addresses. Verify entitlement enforcement, SNI replicas, full-route generation and withdrawal, IPv6 where configured, and restart recovery.
6. Restore traffic only after validation succeeds.

## Validation

Query both controllers from an entitled client using dig @CONTROLLER DOMAIN A and AAAA. For multiple SNI replicas compare the eligible address sets rather than requiring identical round-robin ordering. Verify unauthorized clients are denied. Stop one edge and verify expired or unhealthy leases disappear. Restart a DNS controller and verify it recovers from the backend without edge reprovisioning. Test backend outage and confirm managed answers fail closed when snapshots expire.

## Rollback

Drain traffic and stop all edge agents first. Disable shared mode on all DNS controllers and backend, recreate services, then restart edge agents with shared mode disabled. Verify legacy leases are reprovisioned and entitlement checks succeed before restoring traffic. Keep the database migration in place unless a separately reviewed database rollback is required. Do not reuse stale dataplane rules or assume old leases remain valid.

## Current limitations

This is a proposed operational procedure, not a validated production runbook. Standalone environment forwarding has been reviewed in source. Backend PostgreSQL lifecycle tests and DNS snapshot HTTP tests passed CI. Live cross-service behavior and dataplane cleanup must still be verified before cutover.
