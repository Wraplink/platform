# Session edge affinity rollout and acceptance

## What changes

Selective SNI used a per-domain, per-process rotating index after filtering by DNS family. Unmatched Gaming Hijack All rotated all eligible addresses independently. Either can produce opposite-family answers from different agents. These mechanisms explain a reproducible split. DNS addresses alone cannot establish the cause of an individual production reset or identify the actual upstream egress.

When enabled, DNS Control authenticates the source through its entitlement snapshot, evaluates blocks and mode-specific policy, verifies the managed origin response, and asks Backend for a logical agent on a cache miss. PostgreSQL serializes the decision on the entitlement. DNS Control rebuilds answers only from the selected eligible agent. Selective SNI requires its active domain lease. Dynamic Gaming requires its advertised dynamic capability. Missing IPv6 yields empty NOERROR. Missing safe assignments fail closed. Explicit IP and assigned Full Route take precedence. Agent grant checks, independently resolved destinations, shared quota reservations, usage settlement, proxy authentication and disconnect commands remain in place.

## Merge and release gates

Start with the [maintenance decision](edge-release.md#choose-one-maintenance-procedure). The following list describes the full fleet order. A finance-only upgrade leaves the fleet unchanged. Apply the migration sequence once per database.

1. Run `bash scripts/check-edge-release.sh` from the combined Backend release checkout. Backend main 54f3ffe includes Factory Reset (139), Finance #159 (140–147), Crypto #161 (148) and affinity (149). Verify all 207 SQL files on the deployment host. Never migrate an incomplete checkout. See [acceptance and backup commands](edge-acceptance.md).
2. Merge Backend, edge-agent, DNS Control, Web and Platform in that order after CI and review. No edge-proxy release is required. Back up PostgreSQL and capture policy revision, agent inventory, route generations, outstanding holds, usage journal offsets and current TTLs.
3. Apply migration 149, verify a clean version and confirm edge_settings.enabled is false. Start the compatible Backend. Check authenticated domain and agent snapshots and audit access. No new runtime environment variable is needed.
4. Upgrade agents and check listener-supported v4/v6 addresses, SNI capacity and live authenticated registrations. Follow [shared allocation migration](shared-allocations-migration.md) if needed. Verify WRAPLINK_SHARED_ALLOCATIONS_ENABLED on Backend, agents and controllers and WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED on controllers. Keep existing TLS, control keys, per-agent credentials, allowlists, origin tokens, accounting and persistent volumes.
5. Upgrade every DNS Control with registration enabled. Inspect policy, entitlement, agent and allocation freshness on each. Test a controlled origin from both families and both controllers. Verify reachable listeners and matched healthy replicas for all required SNI domains. An agent missing an applicable lease cannot serve that name even if another node has it.
6. Upgrade Web. Under Admin → Config review Edge failover, then Edge selection strategy. Keep the rollout switch off until versions converge. Exercise Session in an isolated pool first. Enabling or changing strategy is global and can affect active clients on their next lookup. Use a maintenance window and wait for snapshot synchronization plus observed TTLs. Compare success rates, latency, refusals, empty IPv6 replies, pool waits, reservations and usage before broader release.
7. For planned maintenance, add exact IDs to the draining list. Wait for old bindings, existing sockets and outstanding journal settlements before shutdown. A healthy replacement stays selected. A failed socket must reconnect. Cached DNS cannot be recalled.

## Rollback

Turn off consistent selection first and verify every controller sees the revision. Wait for TTLs, allowing for clients that cache longer. Revert Web and DNS Control, then agents and Backend as necessary. Keep migration 149 and the accounting volumes in place. After all readers and writers are reverted, an approved down migration removes affinity, recovery counters and settings audit history. Export audit records first. Reapply defaults to disabled. Do not truncate reservations, allocations, route generations or usage journals.

## Isolated verification

Use disposable PostgreSQL only. With TEST_DATABASE_URL set to a fully migrated clean database run `bash scripts/test-edge-affinity.sh ../backend ../dns-control` from Platform. This uses temporary Go overlays, two DNS handlers and a local origin. It changes settings and creates fixture users and agents. Run separately from other tests. Use Backend's documented EDGE_LOAD_TEST separately. Run `bash scripts/test-gaming-rollout.sh` to check the existing simulated deployment flow. No live DNS change is required.

## Diagnose an incident

- Compare simultaneous A and AAAA on each configured DNS server from the same authorized client. Record TTL, CNAME, HTTPS, SVCB, mode, strategy, revision, selected agent ID, lease expiry and client cache state. Verify both IPs against that agent's current listener inventory. Compare direct DNS, TCP DNS and authenticated DoT where configured. Flush only test-client caches. Check conflicting NAT grants and stale entitlement snapshots before changing policy.
- Check fresh heartbeats, drain list, missed windows, recovery count, replacement budget, pool pressure, expired replicas and SNI slot utilization. Check the entitlement status and binding scope together. A fresh eligible session should have its own grant. Do not delete live bindings or restart all nodes to rebalance. Database outages can use still-valid cached IDs briefly. Subsequent misses fail closed.
- For HTTP 401 check the credential type, rotated secrets and proxy header forwarding. For 403 check administrator grants, network source allowlists and actual NAT egress. Origin DNS has independent authentication. For certificate mismatch verify the configured hostname or IP SAN, trust chain and server name. Never disable verification. Compare effective container configuration, image digest and mounted files to the approved version, redacting sensitive data. Recreate only stale services in an approved window.
- Origin pool selection and traffic forwarding can differ. Check DNS_ORIGIN_AGENT_URL, DNS_GAMING_EDGE_URLS, endpoint health and the actual SNI upstream. Warm bindings can prefer a configured HTTPS IP endpoint. Hostname-only pools and first lookups can resolve elsewhere. Check Full Route destinations and protocols separately.
- To investigate interception, collect time-synchronized captures at a consenting test client and controlled edge. Compare query IDs, answers, handshake timing, sequence/acknowledgment numbers, TTLs and direction. A client-visible reset absent from edge egress suggests interference or an intermediate device. Check application logs, NAT/firewall state, retransmissions and an independent network before attribution. A reset is not proof of injection. Affinity cannot prevent injected resets, DNS interception or external filtering.

## Manual acceptance after approval

- [ ] Use separate IPv4-only and dual-stack clients. Repeat parallel A/AAAA for related names across both controllers after TTL expiry, lease renewal, policy refresh and controller restart. Check normal, blocked, wildcard, explicit SNI, Specific IP, Full Route, Gaming Selective and Hijack All, and Developer rules.
- [ ] Check Google sign-in, YouTube browsing, seeks and multiple simultaneous streams. Record actual ingress and egress for each connection.
- [ ] Check PSN sign-in, EA Sports FC sign-in, matchmaking, a complete online match, voice chat and NAT traversal. Verify assigned TCP and UDP paths.
- [ ] Verify HTTP, HTTPS, SOCKS5 and PS5 access only during an acknowledged session on the selected node. Test shared NAT ambiguity, inactivity, disconnect, reconnect and expired quotas.
- [ ] In staging drain one region, simulate heartbeat loss and database outage, confirm bounded replacement and no automatic failback, then compare cached and new connections. Do not disrupt production.
- [ ] Reconcile per-user bytes, holds, journal replay, idempotent settlement, quota limits and session history before and after the exercise. Record discrepancies and stop rollout on unexplained differences.
