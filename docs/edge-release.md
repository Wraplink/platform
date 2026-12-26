# Session affinity release checklist

These commands are for operator review. Deployment, production probes, activation and rollback each require approval. Use Bash from the Platform root on the appropriate host. Do not run a full-stack update.

- [ ] Confirm all PR checks on the final SHAs. Backend #159 and Web #180 are already on main. Confirm Crypto #161 is reviewed against Backend main with the README resolution below, then integrate 148 before #162. Do not release 149 while 148 is missing. Follow with Agent #88, DNS Control #72, Web #183 and Platform #91. Keep payment switches off. No Proxy release.
- [ ] Compare every installed migration with the deployed artifact. Stop on a dirty ledger, unknown draft schema or checksum drift. Follow [backup, restore and verification](edge-acceptance.md#source-and-database-gates) first. Confirm restore success, WAL recovery point, escrowed secrets, persistent volumes and journal offsets.
- [ ] Record all existing image IDs and immutable rollback tags on each host. Use existing project names and overlays. Ensure no other writer deploys or migrates during the window. Drain or redirect traffic before recreating each instance. A single replica requires a maintenance window.
- [ ] Review [migration allocation](https://github.com/Wraplink/backend/blob/feature/session-edge-affinity/docs/migration-allocation.md). Require a clean verified baseline including Factory Reset at 139. Main b8df5e0 now includes Finance through 147. Match installed SQL hashes before any upgrade. Do not skip 140–148.
- [ ] Verify agents, leases, quota, session and DNS snapshots, read-only probes, both address families and application acceptance before activation.

## Crypto dependency on current main

At review time Backend #161 still targeted the Finance branch. Do not merge into that obsolete base. The release owner must approve the crypto change independently against main. In an isolated integration of b8df5e0 and df8a712 the only conflict was the README. Preserve the Factory Reset instructions from main and the Crypto checkout API link from the crypto branch. Check the resulting README diff against main for additions only. Compare every SQL digest with the reviewed inventory. The isolated integration followed by #162 produced the same code and SQL as the tested combined release. Recheck this on the actual approved commits and require CI against the new base. Never use a version override to bridge a missing dependency.

## Configuration

There is no new environment flag. Migration 149 sets the singleton `edge_settings.enabled=false`. Existing DNS rotation remains active while disabled. Keep the existing Gaming DNS strategy, explicit IP, Full Route, block and proxy settings. Never enable during a mixed fleet. The switch is global to a policy database. There is no per-user percentage or allowlist. A limited trial requires an isolated Backend/database, controllers and agents with only consenting test grants. Directing a few clients at one controller sharing the production database does not isolate the switch.

Check the existing .env and configuration without printing secrets. Do not enable unrelated features during this release.

| Scope | Required checks |
|---|---|
| Backend, DNS, agents | WRAPLINK_SHARED_ALLOCATIONS_ENABLED=true and matching NETWORK_CONTROL_SYNC_KEY of at least 32 characters. Preserve existing session accounting, WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA and journal volumes. Complete [shared allocation migration](shared-allocations-migration.md) separately if necessary. |
| Backend | Existing POSTGRES_DB, POSTGRES_USER, POSTGRES_PASSWORD, JWT_SECRET, FRONTEND_URL, DNS_CONTROL_API_TOKEN and registration allowlists. Preserve WRAPLINK_NETWORK_SESSIONS_ENABLED and NETWORK_USAGE_INGEST_KEY. |
| DNS | WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED=true, registration enabled, WRAPLINK_BACKEND_URL, DNS_CONTROL_AGENT_TOKEN, DNS_UPSTREAM, DNS_ORIGIN_AGENT_URL, DNS_ORIGIN_AGENT_TOKEN and DNS_GAMING_EDGE_URLS as provisioned. Retain DNS_TLS_CERT_DIR for DoT. |
| Agents | Unique EDGE_ID, EDGE_REGION, truthful EDGE_ADDRESSES, EDGE_SNI_ENABLED=true, EDGE_SNI_LISTEN, positive EDGE_SNI_CAPACITY, EDGE_GAMING_DYNAMIC where required. Keep DNS_CONTROL_API_URL, DNS_CONTROL_AGENT_TOKEN, HTTPS WRAPLINK_BACKEND_URL and per-agent WRAPLINK_SESSION_AGENT_TOKEN. Preserve existing WRAPLINK_SNI_SHARED_QUOTA, WRAPLINK_ROUTE_SHARED_QUOTA, EDGE_USAGE_OUTBOX_DIR and accounting configuration. |
| Web | Existing API origin and credentials. domains_view reads and domains_save updates. No new Web secret. |

## Compose commands after approval

Use the existing project and environment on each host. The arrays below are the standard layouts. Add any site overlays exactly as for the running project. Use the existing deployment helper to select DoT and mail overlays and validate accounting. Do not source .env as shell code.

```bash
set -euo pipefail
central=(docker compose --env-file .env -f compose.yml -f compose.prod.yml)
dns=(docker compose --env-file .env -f compose.yml -f compose.dns.yml)
agent=(docker compose --env-file .env -f compose.edge.yml)
# On DoT installations append before operating on DNS.
# dns+=(-f compose.dot.yml)
db() { "${central[@]}" exec -T postgres sh -c 'exec psql -XAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'; }
save_image() {
  local service=$1 cid
  shift
  cid=$("$@" ps -q "$service")
  test -n "$cid"
  docker image tag "$(docker inspect -f '{{.Image}}' "$cid")" "wraplink-rollback/$service:${RELEASE_ID:?}"
}
```

Use a unique RELEASE_ID per release and host. Never overwrite a previous recovery tag. Record the previous Platform checkout, .env and mounted configuration securely. Run each block separately on the indicated host. Use the same project name throughout.

```bash
# Central host, after backup and restore verification
save_image backend "${central[@]}"
save_image web "${central[@]}"
bash services/backend/scripts/check-edge-release.sh
echo 'SELECT version,dirty FROM schema_migrations;' | db
# Stop and compare that result with the signed-off baseline before continuing.
```

```bash
# Central only, one operator. The helper retains the migrate up dependency.
bash scripts/deploy.sh prod --backend-only
test "$(echo "SELECT version,dirty,edge_settings->>'enabled' FROM schema_migrations CROSS JOIN network_domain_policy_revision;" | db)" = '149|f|false'
"${central[@]}" ps backend
# Each dedicated edge host, one drained host at a time
save_image edge-agent "${agent[@]}"
bash scripts/deploy.sh edge
"${agent[@]}" ps edge-agent
# Each controller after agent registrations and leases converge
save_image dns-control "${dns[@]}"
bash scripts/deploy.sh dns
"${dns[@]}" ps dns-control
# Central after every controller sees the correct snapshot
bash scripts/deploy.sh prod --web-only
"${central[@]}" ps web
```

The helper executes Compose up -d --build backend, builds and checks edge-agent before up -d --no-build --wait edge-agent, and uses up -d --build --no-deps for dns-control and web. Stop between services until the previous service is ready. Verify existing resolution while disabled. Save the Admin Config revision and failover settings. Only after separate approval choose Session and enable in Admin → Config → Edge selection strategy. Wait for every controller to observe the new revision.

## Automated acceptance and human checks

Run `python3 -B -m unittest discover -s scripts/affinity` locally first. For authorized live probes use the [client prerequisites, domain selection and failure procedures](edge-acceptance.md). Export ISP and REGION labels on every host. Store output in restricted logs. Use an actual test session in the named mode. The runner never changes modes or grants.

```bash
export ISP=lab REGION=region1
check() { bash scripts/affinity/accept.sh "$1"; }
# Client with DNS1, DNS2, INVENTORY, EDGE, VIDEO_HOST, PSN_HOST, FC_HOST
check gaming
# Developer grant with DEV_HOST and DEV_RELATED
check developer
# Repeat with IPv6 resolver addresses for both controllers.
# Dedicated client with numeric ECHO_IP and ECHO_PORT, repeat for both families
check udp
# Proxy grant, curl >=8.7 and private PROXY_CONFIG_DIR/{http,https,socks5h}.conf
# EGRESS_URL returns a plain IP matching EXPECTED_EGRESS
check proxy
# Each agent with UPSTREAM, dual-stack DEV_HOST and EGRESS_URL
check upstream
# Read-only operator with READONLY_SERVICE, GRANT_ID, EDGE and SWITCHES
check health
# At each corresponding point of the separate staging rehearsal
check drain
export EDGE="${REPLACEMENT_ID:?}" SWITCHES=1
check replacement
check recovered
check expired
# A separate reconnected test grant after explicit revocation
GRANT_ID="${REVOKED_ID:?}" check revoked
```

Run only the relevant command at each phase. Repeat client probes after replacement and recovery with the expected surviving EDGE. Verify the original node independently reaches its configured heartbeat threshold. The recovered check verifies the replacement stays bound. Expiration requires the inactivity timer to elapse. Use a least-privileged libpq service for the grant checks. Confirm forwarding is denied separately after expiration and revocation. Verify HTTPS status against a direct baseline. Use separate DNS probes for managed names that do not offer HTTPS. Repeat on at least two ISPs, mobile and each target region. Review external cache and TTL samples independently.

**Human acceptance required.** Record actual Google sign-in, YouTube playback and seeking, PS5 PSN login, EA FC sign-in, private matchmaking, full match, NAT and voice. Verify application UDP flows and upstream egress. DNS queries and TLS handshakes cannot certify gameplay. Exercise connection interruption only in a dedicated lab. Never stop a production agent for this test.

## Monitoring and rollback

Proposed release thresholds require operator approval. Establish 30 minutes of baseline with comparable traffic. Check every minute through rollout and for 30 minutes after activation. Track DNS error rate, family-specific answers, binding changes, eligible capacity, heartbeat age, snapshot revision, selection latency, PostgreSQL wait time, deadlocks and quota journals. Use DNS and Backend request logs and the existing monitoring dashboard. Compare counts against the same grant, revision and scope.

- Immediately disable on any confirmed split binding, unauthorized forwarding, unexpected origin exposure, accounting mismatch, dirty migration or sustained loss of all eligible agents. Halt deployment on database errors.
- Pause and investigate if managed SERVFAIL rises by 1 percentage point over baseline, selection p99 exceeds 500 ms or doubles, or pool wait p95 exceeds 200 ms for five consecutive minutes. Roll back if unresolved after the next five minutes. Exclude planned negative probes. Treat missing telemetry as a hold.
- Disable in Admin Config first. Confirm every controller has synchronized, wait out the measured TTL and preserve all accounting volumes. Revert only changed services, Web then DNS controllers, agents then Backend. Use the saved compatible configuration and overlays. Recheck the ledger and previous DNS behavior.

```bash
rollback_image() {
  local service=$1 override image
  shift
  image="wraplink-rollback/$service:${RELEASE_ID:?}"
  docker image inspect "$image" >/dev/null
  override=$(mktemp)
  printf 'services:\n  %s:\n    image: "%s"\n' "$service" "$image" >"$override"
  "$@" -f "$override" up -d --no-build --pull never --no-deps --wait "$service"
  rm -f "$override"
}
# Execute individually on the corresponding hosts with the original arrays.
rollback_image web "${central[@]}"
rollback_image dns-control "${dns[@]}"
rollback_image edge-agent "${agent[@]}"
rollback_image backend "${central[@]}"
echo 'SELECT version,dirty FROM schema_migrations;' | db
```

Keep 149 installed for application rollback. Verify compatibility with the finance version actually running. Never rewind active payment, usage or reservation data. A schema downgrade deletes affinity audit and binding history. Use the [restore rehearsal](edge-acceptance.md) only on a separate database. Obtain explicit database recovery approval for any live cutover.
