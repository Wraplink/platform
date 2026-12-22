# WrapLink Gaming DNS | Production upgrade

**Operator-run only.** This is an upgrade of an existing Linux Docker Compose deployment. No command here has been run against your production hosts. Read through rollback first. Run individual blocks, never the entire document. Use a private terminal and an account with Docker access. Protect backups as production secrets.

## 1. Release and maintenance plan

Reviewed GitHub main heads on December 22, 2026. The version check below stops if any relevant main branch has advanced, except for the single Platform commit adding this runbook. Review new changes separately before using another release.

| Host / service | Reviewed revision | Source |
|---|---|---|
| Platform on each host | 56e362e | [Staged upgrade](https://github.com/Wraplink/platform/blob/56e362e/docs/gaming-dns-rollout.md) · [Deploy script](https://github.com/Wraplink/platform/blob/56e362e/scripts/deploy.sh) |
| Backend on central | 11ff010 | [Migration 138](https://github.com/Wraplink/backend/blob/11ff010/migrations/000138_gaming_dns.up.sql) · [Policy API](https://github.com/Wraplink/backend/blob/11ff010/docs/domain-resolution-e2e.md) |
| All Edge Agents | 6f666eb | [Agent settings](https://github.com/Wraplink/edge-agent/blob/6f666eb/docs/new-agent-setup.md) |
| All DNS Control installations | 68c8437 | [Routing and diagnostics](https://github.com/Wraplink/dns-control/blob/68c8437/docs/gaming-strategy.md) |
| Web on central | 7dd5fb7 | [Network administration](https://github.com/Wraplink/web/blob/7dd5fb7/docs/network-center.md) |

Edge Agent advanced four commits since the December 20 instructions. The changes cover certificate setup and ignore files. For standalone agents use §9 during staging, §6B and rollback. Platform edge hosts with extra TLS mounts must retain their existing overrides. The stock Platform edge file alone does not mount origin certificates.

**Order** — inventory and back up all hosts → stage builds → drain affected traffic → migrate once and upgrade Backend → upgrade every agent → upgrade every controller → verify synchronization → upgrade Web → canary → reopen. Platform is orchestration code. Edge Proxy needs no upgrade.

- Use an announced maintenance window or a separate isolated pool. Freeze policy edits, disconnect automation that might redeploy, and serialize database operations. Record the existing strategy if present, active sessions, controller IDs, assigned IPs, route generations, NAT type and the last known-good answers from a test client.
- Remove affected listeners from rotation or use existing perimeter controls. Block new public DNS and direct SNI/route traffic to the retiring pool while leaving management, health, origin resolution and accounting paths available. Allow existing sessions to finish and usage to settle. If DNS addresses are hard-coded, removing a load-balancer target alone may be insufficient. Keep a test source allowed. There is no universal safe firewall command without the site's interfaces and ACLs.
- **Do not cut over a mixed pool.** Old controllers can still redirect unmatched traffic. New agents reject dynamic access without fresh authorization. Old agents ignore the new gate. Agent recreation can interrupt TCP/UDP sessions. If an outage is unacceptable, use a parallel pool and wait for old sessions to drain.
- Do not run a full `deploy.sh prod`, `docker compose down`, volume cleanup, database reset, blanket cache purge, migration force, or credential regeneration. Keep the same Compose project, node IDs, database, volumes, certificates and quota flags.
- The blocks assume the stock Platform layout with existing Git clones in `services/`, the existing `.env` and the standard overlays. A DNS host must reach Backend through its existing private network. The stock DNS definition points to `http://backend:7080`. If you use remote overrides, custom Compose files, external PostgreSQL, different bind mounts, an image-only install or nonstandard units, stop and adapt the commands to that topology. DNS and agent Dockerfiles build linux/amd64 binaries.

## 2. Establish the shell on each host

Open a dedicated Bash session in the **existing Platform repository root** on each machine. Use one session per project. A failed gate can exit the shell. Use the recovery block to reload your saved paths, then redefine the helpers you need. Select `central-dns` if the central installation also runs DNS Control. Choose `edge` on dedicated hosts. Use the actual project name from the listing. Do not paste secrets into the prompts. Use an encrypted, access-controlled backup directory outside any checkout or Docker build context.

```bash
set -euo pipefail
set +x
umask 077
test -f compose.yml && test -f scripts/deploy.sh && test -s .env || { echo "Wrong Platform root or missing .env"; exit 1; }
export ROOT="$PWD"
for tool in git docker python3 curl sha256sum tar; do command -v "$tool"; done
docker compose version
docker version --format '{{.Server.Version}}'
docker compose ls
docker ps --format 'table {{.Names}}\t{{.Label "com.docker.compose.project"}}\t{{.Label "com.docker.compose.service"}}\t{{.Status}}'
df -h "$ROOT"
docker system df
uname -m
read -rp 'Role (central, central-dns, dns, edge): ' ROLE
read -rp 'Existing Compose project name: ' COMPOSE_PROJECT_NAME
read -rp 'Absolute encrypted backup parent directory: ' PARENT
export ROLE COMPOSE_PROJECT_NAME
test -n "$COMPOSE_PROJECT_NAME"
[[ "$PARENT" == /* && -d "$PARENT" && -w "$PARENT" ]]
PARENT=$(realpath "$PARENT")
[[ "$PARENT/" != "$ROOT/"* ]]
SAVE=$(mktemp -d "$PARENT/wraplink-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
export SAVE
printf 'Record this host-specific backup path: %s\n' "$SAVE"
printf '%s\n' "$ROLE" > "$SAVE/role"
printf '%s\n' "$COMPOSE_PROJECT_NAME" > "$SAVE/project"
df -h "$SAVE"
```

If you reconnect, start in the same Platform root and run **only this recovery block** before reloading the functions below. Skip it on first use.

```bash
set -euo pipefail
set +x
umask 077
export ROOT="$PWD"
read -rp 'Existing absolute backup path for this host: ' SAVE
export SAVE
ROLE=$(cat "$SAVE/role")
COMPOSE_PROJECT_NAME=$(cat "$SAVE/project")
export ROLE COMPOSE_PROJECT_NAME
```

**Load these functions in every session.** They reconstruct the stock overlays without evaluating `.env` as shell code. The central and DNS commands deliberately use separate file lists. The Compose project must stay the same.

```bash
case "$ROLE" in
  central) services=(backend web) ;;
  central-dns) services=(backend web dns-control) ;;
  dns) services=(dns-control) ;;
  edge) services=(edge-agent) ;;
  *) echo "Invalid role"; exit 1 ;;
esac
wl_init() {
  core=(-f compose.yml -f compose.prod.yml)
  dnsfiles=(-f compose.yml -f compose.dns.yml)
  edgefiles=(-f compose.edge.yml)
  local -a base
  case "$ROLE" in
    central*) base=("${core[@]}") ;;
    dns) base=("${dnsfiles[@]}") ;;
    edge) base=("${edgefiles[@]}") ;;
  esac
  local settings
  settings=$(docker compose --env-file .env "${base[@]}" config --environment)
  if grep -q '^DNS_TLS_CERT_DIR=.' <<<"$settings"; then
    core+=(-f compose.dns.yml -f compose.dot.yml)
    dnsfiles+=(-f compose.dot.yml)
  fi
  if grep -qx 'MAIL_CENTER_ENABLED=true' <<<"$settings"; then
    core+=(-f compose.mail.yml)
    if grep -qx 'MAIL_AV_ENABLED=true' <<<"$settings"; then core+=(-f compose.mail-av.yml); fi
  fi
}
wl() {
  local target=$1
  shift
  case "$target" in
    edge-agent) docker compose --env-file .env "${edgefiles[@]}" "$@" ;;
    dns-control) docker compose --env-file .env "${dnsfiles[@]}" "$@" ;;
    backend|web|postgres|nginx|migrate) docker compose --env-file .env "${core[@]}" "$@" ;;
    *) return 2 ;;
  esac
}
wl_id() {
  local id
  id=$(wl "$1" ps -q "$1")
  [[ -n "$id" && "$id" != *$'\n'* ]] || { echo "Expected one running $1" >&2; return 1; }
  printf '%s\n' "$id"
}
wl_db() {
  wl postgres exec -T postgres sh -ec 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" "$@"' sh "$@"
}
wl_mounts() {
  docker inspect --format '{{range .Mounts}}{{println .Type .Source .Destination .RW}}{{end}}' "$(wl_id "$1")" | sort
}
wl_status() {
  local id
  id=$(wl_id "$1")
  docker inspect --format '{{.Name}} image={{.Image}} state={{.State.Status}} restarts={{.RestartCount}} {{if .State.Health}}health={{.State.Health.Status}}{{else}}no-healthcheck{{end}}' "$id"
  docker logs --since 10m --tail 80 "$id" 2>&1
}
wl_init
```

Inspect logs only in a protected terminal. They may contain client addresses and domains. Never paste raw logs, expanded Compose configuration or a full `docker inspect` into a ticket.

## 3. Save rollback state before pulling or building

Confirm that every displayed mount matches the existing installation. Do not continue if PostgreSQL, the DNS spool, the usage outbox or content storage is on an unexpected or temporary mount. Do not build over the only copy of a known-good image.

```bash
cd "$ROOT"
git rev-parse HEAD > "$SAVE/platform.sha"
sha256sum .env > "$SAVE/env.sha256"
paths=(.env config)
for p in nginx/generated letsencrypt www/certbot secrets; do
  if [[ -e "$p" ]]; then paths+=("$p"); fi
done
tar -czf "$SAVE/host-config.tgz" -- "${paths[@]}"
tar -tzf "$SAVE/host-config.tgz" >/dev/null
stamp=$(date -u +%Y%m%d%H%M%S)-$$
for s in "${services[@]}"; do
  git -C "services/$s" rev-parse HEAD > "$SAVE/$s.sha"
  id=$(wl_id "$s")
  docker inspect --format '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$id"
  wl_mounts "$s" | tee "$SAVE/$s.mounts"
  old=$(docker inspect -f '{{.Image}}' "$id")
  tag="wraplink-recovery/$s:$stamp"
  docker image tag "$old" "$tag"
  printf '%s\n' "$old" > "$SAVE/$s.image"
  printf 'services:\n  %s:\n    image: %s\n' "$s" "$tag" > "$SAVE/$s.rollback.yml"
  docker image save -o "$SAVE/$s.tar" "$tag"
done
if [[ "$ROLE" == central* ]]; then
  wl_mounts postgres | tee "$SAVE/postgres.mounts"
  wl postgres exec -T postgres sh -ec 'pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
  wl_db -c 'SELECT version,dirty FROM schema_migrations;'
  wl_db -c 'SELECT id,status,last_seen_at FROM network_agent_health ORDER BY id;'
fi
(cd "$SAVE" && sha256sum host-config.tgz *.tar > images.sha256 && sha256sum -c images.sha256)
```

Back up any **external** edge YAML, certificate directories, custom overrides, secret files and symlink targets separately using the paths from your inventory. The host archive only includes the listed paths. Check capacity for image archives, the DB and retained volumes. Keep a second encrypted copy off-host. If config files are inaccessible, stop and use an authorized operator. Do not loosen key permissions.

**Journal safety.** Before any recreation record the actual writable mounts. The standard targets are `/var/lib/edge-agent/usage`, `/var/lib/wraplink/dns-query-spool` and `/var/lib/content-protection`. The stock Proxy journal mount is /var/lib/wraplink. Leave Proxy and its journal running on the original volume. The Platform backup script assumes specific volume names and excludes `.env`. Do not depend on that alone. Take your normal volume snapshots after draining writers. A live file copy is not a consistent journal backup. Never restore an old outbox on top of a newer ledger or remove unsettled holds.

## 4. Fetch and verify reviewed production revisions

Run on each host. This restricts updates to the current role, refuses dirty tracked files, requires `main` and fast-forwards only. Inspect untracked files printed by Git first, particularly any that a Docker build could include. Do not reset or stash production changes automatically. If the existing clone uses a release branch, a fork or custom patches, stop and reconcile it before upgrading.

```bash
cd "$ROOT"
declare -A release=(
  [platform]=56e362e4a53f7f8b6a41e96cd0b11d8a6f2497fd
  [backend]=11ff010a6a4a696d11283ba9ecd2a61849cd9f8d
  [edge-agent]=6f666eb4a931f44787771a0677e65ffebdc03b7e
  [dns-control]=68c8437887bce783d8ad0058baedf49c1eeff5de
  [web]=7dd5fb7138c7c3bac78283a241a752857ba997b7
)
for repo in platform "${services[@]}"; do
  dir="services/$repo"
  if [[ "$repo" == platform ]]; then dir=.; fi
  test -e "$dir/.git"
  test "$(git -C "$dir" branch --show-current)" = main
  git -C "$dir" status --short
  git -C "$dir" diff --quiet
  git -C "$dir" diff --cached --quiet
  remote=$(git -C "$dir" remote get-url origin)
  case "${remote%.git}" in
    "git@github.com:Wraplink/$repo"|"https://github.com/Wraplink/$repo") ;;
    *) echo "Check origin for $repo"; exit 1 ;;
  esac
  git -C "$dir" fetch origin main
  fetched=$(git -C "$dir" rev-parse FETCH_HEAD)
  if [[ "$repo" == platform && "$fetched" != "${release[platform]}" ]]; then
    test "$(git rev-list --parents -n 1 "$fetched")" = "$fetched ${release[platform]}"
    test "$(git diff --name-only "${release[platform]}" "$fetched")" = docs/WrapLink-production-2026-12-22.md
    release[platform]=$fetched
  fi
  test "$fetched" = "${release[$repo]}"
  git -C "$dir" merge-base --is-ancestor HEAD "${release[$repo]}"
  git -C "$dir" diff --name-status HEAD "${release[$repo]}" -- config nginx 'compose*.yml' migrations
done
```

**Pause.** If a change affects a live bind-mounted file, stage it separately or drain first. Git updates may change files visible to running containers. Do not overwrite customized settings. Then, in the same shell:

```bash
for repo in platform "${services[@]}"; do
  dir="services/$repo"
  if [[ "$repo" == platform ]]; then dir=.; fi
  git -C "$dir" merge --ff-only "${release[$repo]}"
  test "$(git -C "$dir" rev-parse HEAD)" = "${release[$repo]}"
done
sha256sum -c "$SAVE/env.sha256"
wl_init
for s in "${services[@]}"; do
  wl "$s" config --quiet
  wl "$s" config --format json | python3 scripts/check-accounting.py
  wl "$s" config --format json | python3 -c '
import json,sys
s=sys.argv[1]
model=json.load(sys.stdin)
service=model["services"][s]
print(s, "project",model["name"])
for mount in service.get("volumes",[]):
    src=mount.get("source","")
    print(mount["target"],model.get("volumes",{}).get(src,{}).get("name",src))
for k in ("WRAPLINK_SHARED_ALLOCATIONS_ENABLED","WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED","WRAPLINK_NETWORK_SESSIONS_ENABLED","WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA","WRAPLINK_ROUTE_SHARED_QUOTA","WRAPLINK_SNI_SHARED_QUOTA","EDGE_ROUTE_USAGE_ENABLED","EDGE_GAMING_DYNAMIC","EDGE_SNI_ENABLED","WRAPLINK_DNS_QUERY_REPORT_ENABLED","SECURE_COOKIES"):
    if k in service.get("environment",{}): print(k,service["environment"][k])
' "$s"
done
```

Compare resolved mounts, project name, flags, node identity and secret references to the inventory **before** continuing. Inspect private settings locally. Only variable names and non-secret flags should be shared.

- No new strategy variable. Preserve the original `.env`, `JWT_SECRET`, database credentials, TLS, `SECURE_COOKIES=true`, `FRONTEND_URL`, protection settings and Proxy credentials.
- Backend and controllers use the matching `NETWORK_CONTROL_SYNC_KEY` of at least 32 characters. Edge Compose maps this to `NETWORK_CONTROL_KEY`. Preserve `DNS_CONTROL_AGENT_TOKEN` separately from `DNS_CONTROL_API_TOKEN`, origin tokens and per-agent `WRAPLINK_SESSION_AGENT_TOKEN`. Keep the same node IDs, public addresses, route inventory, SNI capacities and health endpoints.
- Keep existing `DNS_UPSTREAM`, `DNS_ORIGIN_AGENT_URL`, `DNS_GAMING_EDGE_URLS`, TLS directory and query spool. Check agents can reach both control APIs. Preserve existing DoT, DoH, reverse proxy and mail overlays.
- Confirm `EDGE_AGENT_CONFIG` points at the same YAML. Stock `config/edge-agent.yml` contains literal listener settings. The metered template reads additional environment variables. Do not switch templates during this rollout. `EDGE_GAMING_DYNAMIC` only advertises capability. It cannot select Hijack All.
- Keep quota flags consistent between hosts. An accounting preflight failure is a stop condition. A custom outbox must match its writable mount. Do not enable shared allocations or quota enforcement as an incidental upgrade.

**Compare effective settings before building.** Run on each Platform host. This prints only changed key names. Check every difference privately against the release and stop for unexplained changes. Compare secret values through your existing secret manager across hosts. Never print or rotate them for this test. On central also check the running PostgreSQL credentials against Compose. A successful local socket login alone does not test the migration URL. Keep the existing URL-safe database credentials and verify that the migration service points to this same cluster.

```bash
targets=("${services[@]}")
if [[ "$ROLE" == central* ]]; then targets+=(postgres); fi
for s in "${targets[@]}"; do
  wl "$s" config --format json | python3 -c '
import json,subprocess,sys
s,cid=sys.argv[1:]
model=json.load(sys.stdin)
live=json.loads(subprocess.check_output(["docker","inspect",cid]))[0]
assert live["Config"]["Labels"]["com.docker.compose.project"]==model["name"]
env=dict(x.split("=",1) for x in live["Config"]["Env"])
desired=model["services"][s].get("environment",{})
base=json.loads(subprocess.check_output(["docker","image","inspect",live["Image"]]))[0]
defaults=dict(x.split("=",1) for x in base["Config"]["Env"] or [])
changed=[k for k,v in desired.items() if env.get(k)!=v]
removed=[k for k,v in env.items() if k not in desired and defaults.get(k)!=v]
print(s,"changed or new",sorted(changed),"possibly removed",sorted(removed))
' "$s" "$(wl_id "$s")"
done
```

### Build without replacing running containers

These blocks assume the standard Compose v2 project-service image names, with no custom image tags or compatibility naming. Use the site's normal build proxy environment if required. These commands assume Docker can pull build dependencies. They intentionally leave Proxy, Postgres, mail and Nginx images alone.

```bash
for s in "${services[@]}"; do
  wl "$s" build "$s"
  docker image inspect -f '{{.Id}}' "${COMPOSE_PROJECT_NAME}-$s" > "$SAVE/$s.staged"
done
if [[ "$ROLE" == central* ]]; then
  test -s services/backend/migrations/000138_gaming_dns.up.sql
  wl migrate pull migrate
fi
```

If any build fails, keep the existing containers running. Do not proceed with only part of the fleet staged.

## 5. Final drain, PostgreSQL backup and migration 000138

**Central host only.** Confirm all nodes have staged successfully. Start the maintenance window, drain as described in section 1 and keep the control plane available. Pause admin writes. Capture the inventory below before and after. Preserve pending holds even if their expiry has passed. Do not release them to make the numbers match.

```bash
wl_inventory() {
  wl_db <<'SQL'
SELECT version,dirty FROM schema_migrations;
SELECT revision,updated_at FROM network_domain_policy_revision WHERE singleton;
SELECT mode,count(*) FROM network_domain_policies GROUP BY mode ORDER BY mode;
SELECT state,protocol,count(*) FROM network_route_assignments GROUP BY state,protocol ORDER BY 1,2;
SELECT id,status,last_seen_at,now()-last_seen_at AS age FROM network_agent_health ORDER BY id;
SELECT mode,protocol,state,count(*),sum(upload_bytes),sum(download_bytes)
FROM network_sessions GROUP BY 1,2,3 ORDER BY 1,2,3;
SELECT count(*) AS holds,coalesce(sum(reserved_bytes),0) AS reserved,
       count(*) FILTER (WHERE expires_at < now()) AS past_expiry
FROM proxy_usage_reservations WHERE settled_at IS NULL;
SQL
}
test ! -e "$SAVE/postgres.dump"
wl_inventory | tee "$SAVE/before.txt"
wl_db -Atc 'SELECT row_to_json(p) FROM network_domain_policies p ORDER BY domain' > "$SAVE/policies.before"
wl_db -Atc 'SELECT domain,agent_ip_id,generation,state FROM network_route_assignments ORDER BY domain' > "$SAVE/routes.before"
wl_db -Atc 'SELECT count(*) FROM users' > "$SAVE/users.before"
wl_db -Atc 'SELECT id,reserved_bytes,expires_at FROM proxy_usage_reservations WHERE settled_at IS NULL ORDER BY id' > "$SAVE/holds.before"
wl postgres exec -T postgres sh -ec 'exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$SAVE/postgres.dump"
test -s "$SAVE/postgres.dump"
wl postgres exec -T postgres pg_restore --list < "$SAVE/postgres.dump" > "$SAVE/postgres.list"
for table in users network_domain_policies network_route_assignments proxy_usage_reservations; do
  grep -F "TABLE DATA public $table " "$SAVE/postgres.list"
done
wl postgres exec -T postgres pg_restore --file=/dev/null < "$SAVE/postgres.dump"
(cd "$SAVE" && sha256sum postgres.dump > postgres.sha256 && sha256sum -c postgres.sha256)
```

A readable archive is not proof of a full restore. Verify your normal off-host backup and restore rehearsal before proceeding. Use a separate disposable PostgreSQL 17 instance for restore testing. Never test a restore into the live database. Preserve existing database roles and cluster-level backups separately.

**Migration gate.** The reviewed migration adds one constrained text column with a default of `selective`. The following block permits clean version 137 or an already-applied 138. For any other baseline stop, inspect intermediate migrations and plan a separate upgrade. The stock migration service runs **all pending migrations**. Do not run it concurrently with another rollout. Verify the checked-out migration list before proceeding.

```bash
ls services/backend/migrations/*.up.sql | sort | tail -5
cat services/backend/migrations/000138_gaming_dns.up.sql
baseline=$(wl_db -Atc 'SELECT version,dirty FROM schema_migrations')
case "$baseline" in
  '137|f')
    test "$(ls services/backend/migrations/*.up.sql | sort | tail -1)" = services/backend/migrations/000138_gaming_dns.up.sql
    wl migrate run --rm --no-deps migrate
    ;;
  '138|f') echo 'Migration 138 already applied. Checking existing setting.' ;;
  *) echo "STOP — unexpected migration state $baseline"; exit 1 ;;
esac
test "$(wl_db -Atc 'SELECT version,dirty FROM schema_migrations')" = '138|f'
wl_db -c 'SELECT revision,gaming_dns_strategy FROM network_domain_policy_revision WHERE singleton;'
wl_db -c "SELECT column_default,is_nullable FROM information_schema.columns WHERE table_schema='public' AND table_name='network_domain_policy_revision' AND column_name='gaming_dns_strategy';"
test "$(wl_db -Atc "SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='network_domain_policy_revision' AND column_name='gaming_dns_strategy' AND is_nullable='NO' AND column_default=quote_literal('selective')||'::text'")" = 1
wl_db -Atc 'SELECT row_to_json(p) FROM network_domain_policies p ORDER BY domain' > "$SAVE/policies.after"
wl_db -Atc 'SELECT domain,agent_ip_id,generation,state FROM network_route_assignments ORDER BY domain' > "$SAVE/routes.after"
wl_db -Atc 'SELECT count(*) FROM users' > "$SAVE/users.after"
for item in policies routes users; do
  cmp "$SAVE/$item.before" "$SAVE/$item.after" || { echo "STOP — review $item differences privately"; exit 1; }
done
test "$(wl_db -Atc 'SELECT gaming_dns_strategy FROM network_domain_policy_revision WHERE singleton')" = selective
```

Expected default and current value are `selective`, with a non-null column. A previously configured `hijack_all` is an existing admin decision. Do not overwrite it in SQL. Stop and obtain agreement to change it through an upgraded admin interface before reopening traffic. Live route reconciliation or user activity may legitimately change counters. Investigate differences instead of restoring blindly.

## 6. Upgrade in this order

This runbook separates the one-shot migration from Backend replacement and uses the images staged in section 4. For Backend and Web this is the explicit, prebuilt equivalent of the new production targets, with dependencies intentionally left running. **Do not also run** `bash scripts/deploy.sh prod --backend-only` or `bash scripts/deploy.sh prod --web-only` during the same procedure. Those targets rebuild and the Backend target also processes dependencies. Use the following manual path only with healthy existing dependencies.

Load the health helpers on each host. A missing health check requires functional verification. An unchanged container ID is possible when Docker already has the target image.

```bash
wl_check() {
  local svc=$1
  wl_mounts "$svc" > "$SAVE/$svc.current-mounts"
  diff -u "$SAVE/$svc.mounts" "$SAVE/$svc.current-mounts"
  wl_status "$svc"
}
wl_http() {
  local binding
  binding=$(wl "$1" port "$1" "$2")
  [[ "$binding" == 127.0.0.1:* ]] || { echo "Review binding: $binding"; return 1; }
  curl -fsS --retry 12 --retry-delay 3 --retry-connrefused --max-time 10 -o /dev/null -w 'HTTP %{http_code}\n' "http://$binding$3"
}
wl_reload_nginx() {
  wl nginx exec -T nginx nginx -t
  wl nginx exec -T nginx nginx -s reload
}
```

### A. Backend on central

Confirm the database and mail containers are healthy and the migration gate passed. The Backend image has no shell. Probe it from the host.

```bash
wl backend ps postgres mail backend nginx
test "$(wl_db -Atc 'SELECT version,dirty FROM schema_migrations')" = '138|f'
test "$(wl_db -Atc 'SELECT gaming_dns_strategy FROM network_domain_policy_revision WHERE singleton')" = selective
wl backend up -d --no-deps --no-build --pull never --wait --wait-timeout 120 backend
wl_http backend 7080 /health/live
test "$(docker inspect -f '{{.Image}}' "$(wl_id backend)")" = "$(cat "$SAVE/backend.staged")"
wl_check backend
wl_reload_nginx
wl_db -c 'SELECT revision,gaming_dns_strategy FROM network_domain_policy_revision WHERE singleton;'
```

Require HTTP 200. In a signed-in domains_view administrator session, inspect GET `/api/v1/admin/network/domains` through the public API in browser Network tools. Require HTTP 200, `gaming_dns_strategy=selective`, the SQL revision, and the expected policy total. Do not save changes or export session cookies. Check the actual public dashboard/API path through your reverse proxy. A live process alone does not prove successful queries. Confirm policy counts, existing users and subscriptions before moving to agents.

### B. Every Edge Agent, one drained node at a time

Run on each edge host. This preserves the official accounting validation before recreation. Keep ingress isolated until all controllers are updated. If the preflight fails, do not bypass it.

```bash
wl edge-agent run --rm --no-deps edge-agent -config /etc/edge-agent/config.yml -check-accounting
wl edge-agent up -d --no-deps --no-build --pull never --wait --wait-timeout 120 edge-agent
test "$(docker inspect -f '{{.Image}}' "$(wl_id edge-agent)")" = "$(cat "$SAVE/edge-agent.staged")"
wl_check edge-agent
```

On central, verify the expected ID appears online with fresh heartbeats, capacity and its existing route addresses.

```bash
wl_db -c 'SELECT id,status,sni_capacity,route_capacity,now()-last_seen_at AS age FROM network_agent_health ORDER BY id;'
wl_db -c 'SELECT agent_id,public_ip,enabled,now()-last_seen_at AS age FROM network_route_agent_ips ORDER BY agent_id,public_ip;'
```

Review any registration, grant, content, quota, outbox or reconciliation error. Stop if an agent has a new identity, the wrong mount or stale inventory. Never start two writers with one identity or outbox. Avoid simultaneous exposure of old and new listeners.

### C. Every DNS Control installation

Use the existing central or DNS host session. Confirm the expected DoT overlay is active before replacement. Keep the DNS report spool mounted.

```bash
wl dns-control up -d --no-deps --no-build --pull never --wait --wait-timeout 120 dns-control
test "$(docker inspect -f '{{.Image}}' "$(wl_id dns-control)")" = "$(cat "$SAVE/dns-control.staged")"
wl_check dns-control
wl dns-control port dns-control 53
wl dns-control port --protocol udp dns-control 53
```

On central obtain the current revision. On each controller enter that number at the prompt. This reads the management bearer from the running container metadata into process memory, never into a command argument or printed environment. Use only on the trusted Docker host. It contacts the local management endpoint directly without an HTTP proxy.

```bash
# Central only
wl_db -Atc 'SELECT revision FROM network_domain_policy_revision WHERE singleton'
```

```bash
# Each DNS host
read -rp 'Expected Backend policy revision: ' EXPECTED
DNS_BIND=$(wl dns-control port dns-control 8080)
[[ "$DNS_BIND" == 127.0.0.1:* ]]
python3 - "$(wl_id dns-control)" "$DNS_BIND" "$EXPECTED" <<'PY'
import datetime as dt, json, subprocess, sys, time, urllib.request
cid, bind, expected = sys.argv[1:]
env = json.loads(subprocess.check_output(["docker","inspect","--format","{{json .Config.Env}}",cid]))
token = dict(v.split("=",1) for v in env)["DNS_CONTROL_AGENT_TOKEN"]
if not token:
    raise SystemExit("Empty agent token")
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
req = urllib.request.Request("http://"+bind+"/api/v1/domains/sync-status",
                             headers={"Authorization":"Bearer "+token})
for attempt in range(24):
    try:
        with opener.open(req,timeout=4) as response:
            status=json.load(response)
        print({k:status.get(k) for k in ("enabled","healthy","backend_revision","synced_domains","last_success")})
        if status.get("enabled") and status.get("healthy") and str(status.get("backend_revision"))==expected:
            stamp=dt.datetime.fromisoformat(status["last_success"].replace("Z","+00:00"))
            if 0 <= (dt.datetime.now(dt.timezone.utc)-stamp).total_seconds() < 45:
                break
    except (OSError,ValueError,KeyError) as exc:
        print(type(exc).__name__)
    time.sleep(5)
else:
    raise SystemExit("STOP — no fresh matching policy snapshot")
PY
```

This check uses a conservative 45-second freshness threshold for the stock 15-second controller interval. Check clock synchronization. Confirm a subsequent successful registered agent heartbeat on every node and verify agent health again. Stock agent interval is 10 seconds. Confirm actual DNS behavior from an entitled client. A matching revision by itself does not establish enforcement.

### D. Web on central, last

```bash
wl web up -d --no-deps --no-build --pull never --wait --wait-timeout 180 web
wl_http web 3000 /en/admin/domain-policies
test "$(docker inspect -f '{{.Image}}' "$(wl_id web)")" = "$(cat "$SAVE/web.staged")"
wl_check web
wl_reload_nginx
read -rp 'Public dashboard origin including https:// and no trailing slash: ' DASH
[[ "$DASH" == https://* ]]
curl -fsSL --max-time 30 -o /dev/null -w 'Dashboard HTTP %{http_code}\n' "$DASH/en/admin/domain-policies"
wl_inventory | tee "$SAVE/after.txt"
sha256sum -c "$SAVE/env.sha256"
```

An unauthenticated redirect to sign-in is expected. Log in using an existing administrator. Under **Admin → Network → Domain policies** verify Selective Hijacking is selected. Confirm the Persian and English views, theme, pre-existing rules, permissions and unchanged plan/settings values. A view-only administrator must not be able to save. Keep Selective active. Test Hijack All only in an isolated environment.

### E. Ongoing health and logs

Run in the relevant host session. Use Ctrl-C to stop following logs. A running state without a Docker health check requires the application tests above.

```bash
for s in "${services[@]}"; do
  wl "$s" ps "$s"
  wl_status "$s"
done
read -rp 'Service to follow on this host: ' WATCH
case " ${services[*]} " in
  *" $WATCH "*) wl "$WATCH" logs --since 5m --tail 100 -f "$WATCH" ;;
  *) echo "Choose a service on this host" ;;
esac
```

Stop rollout for repeated restarts, stale policy/agent timestamps, persistent SERVFAIL, rejected control API authentication, unexpected DNS answers, missing mounts, accounting write errors, growing queues, new unresolved aged holds or broken login. Do not reopen public traffic until the canary passes.

## 7. DNS caches and canary tests

Allow a complete policy refresh and registered heartbeat first. Wait for the **largest observed pre-cutover TTL** on affected names, including CNAMEs, ordinary answers, managed answers and any negative cache. Dynamic answers are capped at 10 seconds. The Platform managed TTL is normally 30 seconds. Neither limit bounds third-party resolver, application or negative caches. Restarting the controller replaces its process state. Do not restart PostgreSQL, clear Redis, delete the query spool or wipe Edge Agent state to clear DNS.

Run the appropriate **optional client-side** command only on a test client you control. These clear the local resolver cache for all names. To avoid that, wait for TTL expiry and query the controller directly. For a managed recursive resolver, use its own per-name invalidation only if authorized.

```bash
# Linux with systemd-resolved
sudo resolvectl flush-caches
```

```powershell
# Windows — elevated PowerShell
Clear-DnsClientCache
```

```bash
# macOS
sudo dscacheutil -flushcache
sudo killall -HUP mDNSResponder
```

On PS5 close the game, reconnect the network and restart the console. Check both configured DNS addresses. Avoid a public secondary resolver during an enforcement test. Browser secure DNS, a VPN, encrypted DNS profiles or a router forwarding to another resolver can invalidate the comparison.

### A. DNS matrix from an authorized external client

Use Bash with `dig` and existing, approved test names. Do not invent game domains. Use a known dual-stack unmatched name, unblocked in the applicable scope. Use the actual DNS listener IP, not an internal container address. Repeat on each controller and over its IPv6 listener where configured. If the client uses NAT, confirm the authorized source address.

```bash
read -rp 'Controller IPv4 or IPv6 address: ' DNS
read -rp 'DNS port [53]: ' PORT
PORT=${PORT:-53}
read -rp 'Unmatched public hostname: ' OPEN
read -rp 'Explicit Normal hostname: ' NORMAL
read -rp 'Managed Hijack hostname: ' SNI
read -rp 'Active Full Route hostname: ' ROUTE
read -rp 'Specific IP hostname: ' FIXED
read -rp 'Blocked test hostname: ' BLOCK
read -rp 'Existing child matching a wildcard: ' WILD
read -rp 'Existing child matching a parent rule: ' CHILD
for name in "$OPEN" "$NORMAL" "$SNI" "$ROUTE" "$FIXED" "$BLOCK" "$WILD" "$CHILD"; do
  [ -n "$name" ] || continue
  for type in A AAAA HTTPS SVCB; do
    dig @"$DNS" -p "$PORT" "$name" "$type" +time=4 +tries=1 +noall +comments +answer +authority
  done
  dig @"$DNS" -p "$PORT" "$name" A +tcp +time=4 +tries=1 +noall +comments +answer
done
```

Older dig versions may require TYPE65 for HTTPS and TYPE64 for SVCB. Compare public unmatched and Normal results with an approved ordinary resolver from the same region. Do not submit private policy names to public resolvers. CDN addresses may rotate.

| Check | Pass condition |
|---|---|
| Gaming Selective | Unmatched and Normal names return ordinary answers. No dynamic edge substitution. |
| Managed Hijack | Matches an active, healthy managed SNI allocation. TLS succeeds with the original hostname. Eligible IPv6 edges may synthesize AAAA for IPv4-only origins. |
| Full Route | Matches the acknowledged route IP and family, including child-name matching. Missing active routes fail closed. Incompatible family returns NODATA. |
| Specific IP | Exact configured address for its family, NODATA for the other family. |
| Blocks and protection | REFUSED for applicable blocks and blocked aliases. Existing adult/social restrictions and safe search apply in their configured modes. |
| Precedence | Applicable security blocks win. Then exact, most specific wildcard, nearest applicable parent and finally fallback. Test conflicting names already in the policy set. |
| HTTPS/SVCB | Gaming redirects expose no alternative service address hints. Ordinary names retain appropriate records. |
| Negative answers | Known nonexistent ordinary name returns NXDOMAIN. A known absent type gives NOERROR and no addresses. Investigate unexpected SERVFAIL. |
| Developer | Switch the same authorized test account to Developer and repeat with Developer-only and Gaming-only rules. Only applicable policies should affect each name. |
| Unauthorized client | From a distinct unentitled source expect refusal. Avoid host loopback tests because an explicit loopback exception may apply. |

For an authorized BIND recursive cache only, use the following on the resolver host for one affected name at a time. Include each affected alias separately. Skip this for DNS Control itself.

```bash
read -rp 'Exact cached public FQDN: ' FQDN
[[ "$FQDN" =~ ^[[:alnum:]][[:alnum:]._-]+$ ]]
sudo rndc flushname "$FQDN"
```

For managed TLS, use an existing HTTPS endpoint. An HTTP 401 or 403 after a valid TLS exchange can be expected for a protected service. For direct dynamic rejection choose an unmatched name with no managed target and the actual public SNI listener. A successful direct TLS connection under Selective is a stop condition. A timeout alone is inconclusive. Confirm listener reachability using the managed control and inspect agent rejection logs.

```bash
read -rp 'Managed SNI edge IPv4 address: ' MANAGED_IP
read -rp 'Dynamic-capable SNI edge IPv4 address: ' DYNAMIC_IP
read -rp 'Public TLS port [443]: ' TLS_PORT
TLS_PORT=${TLS_PORT:-443}
curl --noproxy '*' --connect-timeout 8 --max-time 15 --resolve "$SNI:$TLS_PORT:$MANAGED_IP" -sS -o /dev/null -w 'Managed HTTP %{http_code}\n' "https://$SNI:$TLS_PORT/"
if openssl s_client -connect "$DYNAMIC_IP:$TLS_PORT" -servername "$OPEN" -brief </dev/null; then
  echo 'STOP — investigate unexpected direct TLS acceptance'
else
  echo 'Confirm the policy rejection in agent logs'
fi
```

For enabled DoT use the configured certificate hostname and listener port. For DoH verify the existing endpoint using its normal authenticated client. Do not expose the private management API as a DoH endpoint.

```bash
read -rp 'DoT certificate hostname: ' DOT_NAME
read -rp 'Public DoT port [853]: ' DOT_PORT
openssl s_client -connect "$DOT_NAME:${DOT_PORT:-853}" -servername "$DOT_NAME" -verify_hostname "$DOT_NAME" -verify_return_error -brief </dev/null
```

### B. TCP and UDP Full Route

Use an existing **controlled TCP/UDP echo service** with a matching active route and permitted port. Never send arbitrary payloads to EA, PSN or unrelated production endpoints. A UDP port scan cannot establish forwarding. For application-specific routes use the real protocol and verify a reply, both directions in counters and the assigned agent. Repeat with separate IPv4 and IPv6 routes if available. A single assigned IP need not cover both families.

```bash
read -rp 'Controlled echo route hostname: ' ECHO_NAME
read -rp 'Expected assigned route IP: ' EXPECT_IP
read -rp 'Allowed TCP and UDP echo port: ' ECHO_PORT
python3 - "$DNS" "$PORT" "$ECHO_NAME" "$EXPECT_IP" "$ECHO_PORT" <<'PY'
import ipaddress, os, socket, subprocess, sys
dns, port, name, expected, echoport = sys.argv[1:]
ip = ipaddress.ip_address(expected)
kind = "AAAA" if ip.version == 6 else "A"
answers = subprocess.check_output(["dig","@"+dns,"-p",port,name,kind,"+short","+time=4","+tries=1"],text=True)
if [ipaddress.ip_address(v) for v in answers.split()] != [ip]:
    raise SystemExit("STOP — route address mismatch")
for protocol in (socket.SOCK_STREAM, socket.SOCK_DGRAM):
    with socket.socket(socket.AF_INET6 if ip.version == 6 else socket.AF_INET, protocol) as sock:
        sock.settimeout(6)
        sock.connect((str(ip),int(echoport)))
        data = os.urandom(32)
        sock.sendall(data)
        reply = sock.recv(512)
        if protocol == socket.SOCK_STREAM:
            while reply and len(reply) < len(data):
                part = sock.recv(len(data)-len(reply))
                if not part:
                    break
                reply += part
        if data != reply:
            raise SystemExit("Echo mismatch")
        print(protocol.name, "round trip passed")
PY
```

### C. Proxy, accounts, protection and accounting

- **Proxy** — Keep existing nodes and ports. Verify HTTP forwarding, HTTPS CONNECT, SOCKS5 and enabled SOCKS5 UDP with the configured client. Verify V2Ray profile import where used, correct and incorrect authentication on a test account, and PS5 IP authorization from the saved public IP. Use a controlled UDP echo destination through a SOCKS5 UDP-capable client. Do not put passwords in URLs or command history.
- **Connections** — Check existing sign-in, saved network IPs, quick connect, switching between Gaming, Developer and Proxy, DNS reachability and the Proxy suggestion. Check entitlement expiration, quota denial and blocked destinations with prepared test accounts. Do not expire real customers or exhaust their plans.
- **Accounting** — Use a known test subscription. Capture the queries below before and after a controlled upload and download. Confirm both directions increase in the appropriate sessions and the customer usage view after settlement. Full Route includes forwarded IP overhead. Ordinary direct traffic should not create edge usage. Confirm shared allowances, unlimited counters, journal retries and held reservations remain explainable. No duplicate charges or unexplained loss of holds.
- **Sessions** — Confirm the online list, activity renewal, sliding inactivity expiry and administrative disconnect using only the test account. Verify the disconnected stream closes and the user can reconnect as authorized. Verify the DNS report view continues to receive queries and that spool and usage queues drain.
- **Administration** — Compare existing routes, block scopes, safe-search settings, saved networks, identities, plan limits, RBAC, translations and theme. Verify the ordinary user and a view-only admin cannot modify the strategy. Confirm no unexpected settings reset.

```bash
# Central host
read -rp 'Test subscription UUID: ' SUB
wl_db -v sub="$SUB" <<'SQL'
SELECT id,used_bytes,data_limit_bytes,unlimited_bandwidth
FROM user_subscriptions WHERE id=:'sub'::uuid;
SELECT mode,protocol,state,upload_bytes,download_bytes,last_activity_at,last_report_at
FROM network_sessions WHERE subscription_id=:'sub'::uuid ORDER BY last_report_at DESC LIMIT 20;
SELECT count(*) AS open_holds,coalesce(sum(reserved_bytes),0) AS bytes_held,
       min(expires_at) AS earliest_expiry
FROM proxy_usage_reservations WHERE subscription_id=:'sub'::uuid AND settled_at IS NULL;
SQL
wl_inventory
```

**Reconcile pre-existing reservations on central** after the canary and again after the normal settlement window. Run once per results file. A hold may settle legitimately. Investigate any missing ID, changed reservation size, unexplained expiry or repeated charge before release. Compare the settled bytes to the matching node journal and subscription delta. Never replay or release a hold manually.

```bash
wl_db -Atc 'SELECT id,reserved_bytes,settled_at,upload_bytes,download_bytes,(unlimited AND route_allocation_id IS NOT NULL) FROM proxy_usage_reservations ORDER BY id' > "$SAVE/holds.current"
python3 - "$SAVE" <<'PY'
from pathlib import Path
import sys
d=Path(sys.argv[1])
before={r.split("|")[0]:r.split("|")[1] for r in (d/"holds.before").read_text().splitlines()}
pending=set(before)
settled=0
with (d/"holds.current").open() as rows:
    for row in rows:
        key,size,at,up,down,uncapped=row.rstrip("\n").split("|")
        if key not in before: continue
        if size!=before[key] or (uncapped!="t" and int(up)+int(down)>int(size)):
            raise SystemExit("STOP: reservation mismatch "+key)
        pending.remove(key)
        settled+=bool(at)
print("baseline",len(before),"settled",settled,"still open",len(before)-settled-len(pending))
if pending: raise SystemExit("STOP: missing reservations "+str(len(pending)))
PY
```

### D. Physical PS5 and EA Sports FC

1. Record UTC time, game build, region, ISP, NAT type, source address and connection mode. Compare the same account and network against a known-good ordinary DNS baseline.
2. Activate Gaming with Selective. Confirm the saved IP and subscription. Restart PS5 and the game after cache expiry. Run Test Internet Connection, verify PSN sign-in, store and party chat.
3. Verify EA login, menus, Ultimate Team or the relevant online mode, matchmaking, invitations, joining a friend and voice.
4. Complete a full match, reconnect and complete another match. Compare latency, loss, disconnects, NAT traversal and regional server selection. Repeat under IPv4 and dual stack where available.
5. Match timestamps to DNS reports, answer families, aliases, HTTPS/SVCB, actual TCP/UDP destinations, STUN replies and route counters. A TLS SNI edge does not transport arbitrary game UDP, QUIC or non-TLS TCP. Do not add broad game wildcards. Keep failed results and redacted evidence.

In an isolated test deployment with its own database, optionally repeat with Hijack All. Confirm unmatched Gaming names alone change to eligible dynamic SNI addresses, explicit policies still win and Developer and Proxy remain unchanged. Restore Selective there, wait for convergence and verify dynamic streams close and settle. Never toggle the production singleton for this experiment.

Only restore general traffic after the agreed canary passes. Open one pool at a time and monitor usage, holds, DNS failures and sessions. A passing server test does not prove game compatibility.

## 8. Component rollback

**First isolate the affected pool.** If Hijack All was enabled, set Selective through the upgraded UI and verify controller sync and agent heartbeats before rollback. If the UI or backend is down, keep traffic drained. Do not downgrade both controllers and agents into public service simply to get a green process status. Old DNS Control can reintroduce the explicit-policy bypass and old agents can admit direct dynamic traffic.

Use the same host-specific backup path, project and functions from section 2. These commands use the tagged previous images and unchanged configuration. They do not reset Git, restore a database, rerun migration or replace volumes. If the Compose model or live configuration differs from the old version, stop and review the archived configuration and recorded Git SHAs first. Never overwrite a newer config archive, certificate or identity blindly.

```bash
wl_rollback() {
  local svc=$1 old tag actual
  case " ${services[*]} " in *" $svc "*) ;; *) echo "Wrong host for $svc"; return 1 ;; esac
  (cd "$SAVE" && sha256sum -c images.sha256) || return 1
  sha256sum -c "$SAVE/env.sha256" || return 1
  old=$(cat "$SAVE/$svc.image") || return 1
  tag=$(awk '$1=="image:" {print $2}' "$SAVE/$svc.rollback.yml") || return 1
  if ! docker image inspect "$tag" >/dev/null 2>&1; then
    docker image load -i "$SAVE/$svc.tar" || return 1
  fi
  actual=$(docker image inspect -f '{{.Id}}' "$tag") || return 1
  [[ "$actual" == "$old" ]] || { echo "STOP — rollback image mismatch"; return 1; }
  wl "$svc" -f "$SAVE/$svc.rollback.yml" config --quiet || return 1
  wl "$svc" -f "$SAVE/$svc.rollback.yml" up -d --no-build --pull never --no-deps --force-recreate --wait --wait-timeout 180 "$svc" || return 1
  [[ "$(docker inspect -f '{{.Image}}' "$(wl_id "$svc")")" == "$old" ]] || return 1
  wl_check "$svc"
}
```

Run only the necessary blocks. For a full reversal use reverse order with the pool isolated. Keep the previous image override in use until a replacement release is approved. A future ordinary Compose build can otherwise replace the rollback image.

**Web, central host**

```bash
wl_rollback web
wl_http web 3000 /en/admin/domain-policies
wl_reload_nginx
```

**DNS Control, each affected controller** — keep it drained until compatible behavior is verified. Repeat the synchronization checks. A legacy controller can report healthy while applying the old strategy.

```bash
wl_rollback dns-control
```

**Edge Agent, each affected edge** — confirm outstanding journal entries are readable by the previous build and no second writer exists. Recheck grants, heartbeats, reserved usage and both route protocols.

```bash
wl_rollback edge-agent
```

**Backend, central host** — roll back Web first if the older API lacks the setting. Leave the additive column. New controllers default to Selective on a missing strategy field.

```bash
wl_rollback backend
wl_http backend 7080 /health/live
wl_reload_nginx
wl_inventory
```

**Platform tooling** has no running container. Inspect its previous source in a separate directory if needed. Do not run deployment commands from that directory. It does not contain the live project configuration.

```bash
mkdir -p "$SAVE/platform-before"
git archive "$(cat "$SAVE/platform.sha")" | tar -xf - -C "$SAVE/platform-before"
git diff --stat "$(cat "$SAVE/platform.sha")" HEAD -- scripts compose.yml 'compose.*.yml' config
```

**Migration failure** — stop immediately, keep existing application containers if still healthy, inspect the one-shot command output and query `schema_migrations`. If dirty, do not force a version, rerun blindly or drop the column. Have the database operator reconcile actual schema and migration state. Routine application rollback leaves migration 138 installed. Its down script removes the saved strategy. A live DB restore would also rewind usage, reservations and user changes. Treat disaster recovery as a separate, authorized operation with point-in-time recovery and ledger reconciliation.

After recovery, repeat the DNS, accounting, session and authorization tests before reopening. Retain encrypted backups until the recovery window closes.

## 9. Standalone Edge Agent hosts only

Use this **instead of** the Platform edge blocks if the existing project uses `docker-compose.yml`, `.env.local` and `config.yml` in the agent clone. Run the first block during staging, the second during §6B and the last only for rollback. Keep this dedicated Bash shell open. Save the path printed below. Preserve external certificate directories, renewal hooks and custom state with your protected backups. Stop for other overlays or a different usage mount. This uses a tracked-only build context to keep local credentials outside Docker builds.

```bash
set -euo pipefail
set +x
umask 077
test -s .env.local
test -s config.yml
test "$(uname -m)" = x86_64
docker compose ls
export COMPOSE_PROJECT_NAME=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' edge-agent)
test -n "$COMPOSE_PROJECT_NAME"
test "$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' edge-agent)" = "$PWD"
read -rp 'Encrypted backup parent outside this clone: ' PARENT
PARENT=$(realpath "$PARENT")
[[ "$PARENT/" != "$PWD/"* ]]
SAVE=$(mktemp -d "$PARENT/agent-XXXXXXXX")
echo "$SAVE"
git rev-parse HEAD > "$SAVE/previous.sha"
cp -p .env.local config.yml "$SAVE/"
sha256sum .env.local config.yml > "$SAVE/config.sha256"
docker inspect -f '{{.Image}}' edge-agent > "$SAVE/old.id"
docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' edge-agent | tee "$SAVE/files"
agent_mounts() { docker inspect -f '{{range .Mounts}}{{println .Source .Destination .RW}}{{end}}' edge-agent | sort; }
agent_mounts | tee "$SAVE/mounts"
grep -F ' /var/lib/edge-agent/usage true' "$SAVE/mounts"
oldtag="wraplink-recovery/agent:$(date -u +%s)"
docker image tag "$(cat "$SAVE/old.id")" "$oldtag"
docker image save -o "$SAVE/agent.tar" "$oldtag"
sha256sum "$SAVE/agent.tar" > "$SAVE/archive.sha256"
printf 'services:\n  edge-agent:\n    image: %s\n' "$oldtag" > "$SAVE/old.yml"
test "$(git branch --show-current)" = main
git diff --quiet
git diff --cached --quiet
git fetch origin main
pin=6f666eb4a931f44787771a0677e65ffebdc03b7e
test "$(git rev-parse FETCH_HEAD)" = "$pin"
git merge --ff-only "$pin"
test "$(git rev-parse HEAD)" = "$pin"
agent_files=(-f docker-compose.yml)
if grep -q ' /etc/edge-agent/tls ' "$SAVE/mounts"; then
  agent_files+=(-f docker-compose.tls.yml)
  tls=$(awk '$2=="/etc/edge-agent/tls"{print $1}' "$SAVE/mounts")
  test -s "$tls/fullchain.pem"
  test -s "$tls/privkey.pem"
  openssl x509 -in "$tls/fullchain.pem" -noout -checkend 86400
fi
agent_compose() { docker compose --env-file .env.local "${agent_files[@]}" "$@"; }
agent_compose config --quiet
agent_compose config --format json | python3 -c '
import json,sys
m=json.load(sys.stdin)
for v in m["services"]["edge-agent"]["volumes"]:
    src=v["source"]
    print(m.get("volumes",{}).get(src,{}).get("name",src),v["target"],v.get("read_only",False))'
git archive "$pin" | docker build -t "wraplink-staged/agent:$pin" -
printf 'services:\n  edge-agent:\n    image: wraplink-staged/agent:%s\n' "$pin" > "$SAVE/new.yml"
```

Compare resolved sources to the original mounts. Confirm the same TLS directory is read-only and the same journal volume is writable. Verify the original overlay list. After drain, snapshot the journal consistently and confirm Backend is ready.

```bash
sha256sum -c "$SAVE/config.sha256"
agent_compose -f "$SAVE/new.yml" run --rm --no-deps edge-agent -check-accounting
agent_compose -f "$SAVE/new.yml" up -d --no-deps --no-build --pull never --wait --wait-timeout 120 edge-agent
test "$(docker inspect -f '{{.Image}}' edge-agent)" = "$(docker image inspect -f '{{.Id}}' "wraplink-staged/agent:$pin")"
agent_mounts | diff -u "$SAVE/mounts" -
agent_compose ps
docker logs --since 5m --tail 100 edge-agent
```

Repeat §6B central checks. For native TLS, run from an allowed DNS Control source using the actual origin hostname. Require a trusted chain and matching name, then verify authenticated origin resolution through the controller. Do not change firewall rules or generate new certificates during cutover.

```bash
read -rp 'Origin TLS hostname: ' ORIGIN
read -rp 'Origin TLS port [9092]: ' OP
openssl s_client -connect "$ORIGIN:${OP:-9092}" -servername "$ORIGIN" -verify_hostname "$ORIGIN" -verify_return_error -brief </dev/null
```

**Standalone rollback only**, after the isolation and journal checks in §8. Use the same shell and original overlays.

```bash
sha256sum -c "$SAVE/config.sha256" "$SAVE/archive.sha256"
docker image load -i "$SAVE/agent.tar"
test "$(docker image inspect -f '{{.Id}}' "$oldtag")" = "$(cat "$SAVE/old.id")"
agent_compose -f "$SAVE/old.yml" up -d --no-build --pull never --no-deps --force-recreate --wait --wait-timeout 120 edge-agent
test "$(docker inspect -f '{{.Image}}' edge-agent)" = "$(cat "$SAVE/old.id")"
agent_mounts | diff -u "$SAVE/mounts" -
docker logs --since 5m --tail 100 edge-agent
```
