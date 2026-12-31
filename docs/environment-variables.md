# WrapLink environment variables and cross-service relationships

This is the operator reference for the **central platform**, **standalone Backend**, **DNS Control**, **Edge Agent**, and **Edge Proxy**. Based on the tracked `compose.yml`, `compose.prod.yml`, `compose.dns.yml`, `.env.example`, and service YAML templates. A variable in `.env` is **not** automatically available inside a container: it must be passed by `env_file` or `environment`. Compose substitutes its own YAML; Go applications expand `${NAME}` placeholders in their mounted configuration files.

## 1. Critical cross-project mappings

| Central Backend / platform | DNS Control | Edge Agent | Relationship and purpose |
| --- | --- | --- | --- |
| `NETWORK_CONTROL_SYNC_KEY` | `NETWORK_CONTROL_SYNC_KEY` | `NETWORK_CONTROL_KEY` | **Same secret**. Authenticates DNS Control / Edge Agent to Backend control-plane endpoints. The edge key is only required by current validation when Full Route is enabled, but configure it for integration. |
| `DNS_CONTROL_API_TOKEN` | `DNS_CONTROL_API_TOKEN` (api.origin_ipv4_token) | — | Configure the same value in Backend and DNS Control for Full Route origin IPv4 lookups. |
| `DNS_CONTROL_AGENT_TOKEN` | `DNS_CONTROL_AGENT_TOKEN` (agent.token) | Used by Edge Agent registration (`config/edge-agent.yml`) | DNS Control agent-registration credential. **Do not assume it equals** `DNS_CONTROL_API_TOKEN`. Confirm the actual endpoint authentication and provision accordingly. |
| `DNS_CONTROL_API_URL` | DNS Control `API_LISTEN` plus reverse proxy | `DNS_CONTROL_API_URL` | URL points **to** DNS Control, not to Backend. Central Compose uses `http://dns-control:8080`; remote Edge uses `https://dns-api.wraplink.ir`. |
| Backend's own HTTP address | `WRAPLINK_BACKEND_URL` | `WRAPLINK_BACKEND_URL` | Both services point to Backend. Central Compose uses `http://backend:7080`; standalone hosts use a reachable HTTPS URL such as `https://api.wraplink.ir`. |
| `NETWORK_USAGE_INGEST_KEY` | — | `NETWORK_USAGE_INGEST_KEY` | Matching dedicated secret for Backend and the Edge Agent usage sender. |
| `WRAPLINK_ALERT_INGEST_KEY` | `WRAPLINK_ALERT_INGEST_KEY` (Compose runtime) | Optional sender integration | Shared alert-ingest authentication. Distinct from control and usage keys. |
| `NODE_ID` / `NODE_REGION` / `NODE_PUBLIC_IP` | Same variable names | `EDGE_AGENT_ID` / `EDGE_AGENT_REGION` / `EDGE_PUBLIC_IP` | Independent identities and advertised addresses; **not shared values**. Each node ID must be unique and each advertised IP reachable. |
| `APP_ENV` | `WRAPLINK_ENVIRONMENT` via Compose | N/A | Central Compose maps `APP_ENV` into DNS Control environment for alert/runtime behavior. |
| `FRONTEND_URL` | N/A | N/A | Browser-facing origin; Backend uses it for frontend URL and its tracked CORS allowlist. |

**Security:** generate high-entropy secrets, store in restricted `.env` / `.env.local`, and never put values in commits, logs, PR descriptions, or chat. Use a secret manager when available. Rotating a shared key requires coordinated rollout to every consumer.

## 2. Central platform variables (`Wraplink/platform/.env`)

| Variable | Used by / where | Description | Requirement |
| --- | --- | --- | --- |
| `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD` | Compose Postgres, migration, Backend `DATABASE_URL` | Database name, role and password | Required |
| `JWT_SECRET` | Backend security.jwt-secret | JWT signing secret, minimum 64 chars per Backend validation | Required |
| `NETWORK_USAGE_INGEST_KEY` | Backend network.usage-ingest-key | Authenticates usage ingestion | Optional feature; >=32 chars if set |
| `NETWORK_CONTROL_SYNC_KEY` | Backend and DNS Control | Shared control synchronization secret | Required by central Compose |
| `DNS_CONTROL_API_TOKEN` | Backend and DNS Control | Full Route origin IPv4 bearer token | Required by central Compose |
| `DNS_CONTROL_AGENT_TOKEN` | DNS Control agent.token | Agent registration credential | Required for registration |
| `WRAPLINK_NETWORK_SESSIONS_ENABLED` | Backend runtime (Compose forwards explicitly) | Experimental authenticated session reporting and disconnect-command API | **false in production until full rollout is verified** |
| `WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED` | DNS Control runtime (Compose passes through) | Use paginated Backend-authoritative agent snapshots instead of local agent inventory | **false by default**; enable only after Backend and Edge Agent heartbeat rollout |
| `PAYMENTS_DEV_SETTLEMENT_KEY` | Backend payments.dev-settlement-key | Development-only settlement | Optional; never enable in production |
| `DNS_LISTEN` | DNS Control DNS listener (central Compose overrides to `:53`) | UDP/TCP DNS bind | Default `:53` |
| `DNS_UPSTREAM` | DNS Control upstream | Comma-separated upstream `IP:53` entries | Default two public resolvers |
| `DNS_TLS_CERT_DIR` | Platform DNS over TLS | Absolute host directory containing `fullchain.pem` and `privkey.pem`, readable by container UID `10001` | Required when using `compose.dot.yml`. Example `/etc/wraplink/dns-tls` |
| `DNS_ORIGIN_AGENT_URL` | DNS Control origin DNS resolver | Optional comma-separated HTTPS Edge Agent base URLs (requires multi-origin pool support); legacy single private HTTP origin supported | Blank by default |
| `DNS_ORIGIN_AGENT_TOKEN` | DNS Control -> Edge Agent | Shared private bearer token required by the designated Edge Agent's `/api/v1/dns/resolve` endpoint | Required when origin agent delegation enabled |
| `API_LISTEN` | DNS Control HTTP API (central Compose overrides to `:8080`) | API bind address | Default `:8080` |
| `PLATFORM_HOST` | Deployment scripts / hostname setup | Public platform hostname | Deployment-dependent |
| `WEB_PORT`, `BACKEND_PORT`, `DNS_API_PORT`, `DNS_PORT` | Production Compose published ports | Host-side bindings | Optional defaults 3000/7080/8080/53 |
| `NODE_PUBLIC_IP_MODE` | Deployment scripts | Automatic versus manual advertised public IP selection | Use manual behind NAT |
| `NODE_ID`, `NODE_REGION`, `NODE_PUBLIC_IP` | DNS Control node registration | Unique identity, region, advertised DNS address | Required for registered DNS node |
| `FRONTEND_URL` | Backend, Compose | Public browser-facing origin and CORS entry | Required for Backend |
| `APP_ENV` | Backend, DNS Control runtime | development/production | Required for Backend |
| `SECURE_COOKIES` | Backend security.secure-cookies | HTTPS session-cookie security | **true in production** |
| `COOKIE_DOMAIN` | Backend security.refresh-cookie-domain | Configured cookie domain; current auth cookie writers do not apply it, so cookies remain host-only | Optional; leave blank for same-origin deployment |
| `BACKEND_TRUSTED_PROXIES` | Deployment config/scripts; not directly mapped in tracked Backend YAML | Trusted reverse proxies | Check generated config before relying on it |
| `WRAPLINK_BOOTSTRAP_ADMIN_EMAIL`, `WRAPLINK_BOOTSTRAP_ADMIN_PASSWORD` | Backend runtime (read directly from env) | Admin bootstrap; password 16–1024 chars | Optional; both together |
| `EDGE_ENABLED`, `EDGE_ID`, `EDGE_REGION`, `EDGE_ADDRESSES` | Platform edge deployment scripts/config | Optional platform-managed edge identity | Only if platform edge enabled |
| `EDGE_ROUTE_PUBLIC_IPS`, `EDGE_ROUTE_CAPACITY`, `EDGE_SNI_CAPACITY` | Platform edge deployment scripts/config | Advertised route IPs and capacities | Edge-specific |
| `EDGE_SNI_ENABLED`, `EDGE_SNI_LISTEN` | Platform edge deployment scripts/config | SNI listener settings | Edge-specific |
| `PROXY_ENABLED`, `SOCKS5_PROXY_HOST`, `SOCKS5_PROXY_PORT` | Deployment scripts | Optional outbound SOCKS5 proxy | Optional; not Docker daemon proxy |
| `BUILD_HTTP_PROXY`, `BUILD_HTTPS_PROXY` | Compose build args | Image-build proxy | Optional |
| `MAIL_DOMAIN`, `MAIL_HOSTNAME`, `SMTP_FROM` | Mail container, Backend SMTP sender | Sending domain, host and From address | Mail-specific |
| `MAIL_PROXY_ENABLED`, `MAIL_PROXY_HOST`, `MAIL_PROXY_PORT`, `MAIL_PROXY_USERNAME`, `MAIL_PROXY_PASSWORD` | Mail container | SOCKS5 SMTP egress | Optional |
| `NEXT_PUBLIC_TURNSTILE_SITE_KEY` | Web image build | Public CAPTCHA site key | Optional; build-time |
| `TURNSTILE_SECRET_KEY` | Backend runtime | Private CAPTCHA verification key | Optional; server-only |
| `GOOGLE_OAUTH_CLIENT_ID` | Backend runtime | Google OAuth web application client ID | Optional |
| `GOOGLE_OAUTH_CLIENT_SECRET` | Backend runtime | Google OAuth web application client secret | Optional; server-only |
| `GOOGLE_OAUTH_REDIRECT_URI` | Backend runtime | Exact browser-facing OAuth callback URL, ending in `/api/v1/auth/google/callback` | Required to enable Google sign-in |
| `WRAPLINK_SLACK_WEBHOOK_URL` | Backend runtime | Slack notifications | Optional |
| `WRAPLINK_ALERT_INGEST_KEY`, `WRAPLINK_ALERT_API_URL` | Backend / DNS Control alerts; edge senders | Shared alert auth and target API | Optional |
| `WRAPLINK_DIAGNOSTICS_TOKEN` | Standalone Edge Agent only (when explicitly enabled in `config.yml`) | Private diagnostics HTTP API authentication token; not needed for agent registration/heartbeats | Optional; diagnostics disabled by default |

Compose also sets fixed `SMTP_HOST=mail`, `SMTP_PORT=25`, `SMTP_ALLOW_PLAINTEXT_INTERNAL=true`, `BACKEND_INTERNAL_URL=http://backend:7080`, and `BACKEND_PROXY_TRUST_NEXT_FORWARDED_FOR=true`. They are **container environment settings**, not independent `.env.example` entries.

## Coordinated agent-registry upgrade

Deploy compatible Backend (including migration `000046_agent_health`) and Edge Agents first, verify `network_agent_health` has fresh online records, then enable `WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED=true` in the DNS Control environment and recreate DNS Control. Backend Full Route eligibility requires both route IP inventory and Backend agent-health heartbeats; do not deploy it ahead of compatible Edge Agents on a live Full Route fleet without a maintenance window. The flag controls DNS Control snapshots only, **not** Backend route eligibility. See [Backend rollout guide](https://github.com/Wraplink/backend/blob/master/docs/agent-registry-rollout.md).

### Online network sessions (experimental)

| Variable | Service | Default | Description |
|---|---|---|---|
| `WRAPLINK_NETWORK_SESSIONS_ENABLED` | Backend | `false` | Registers authenticated agent session-report, command-poll, and acknowledgement endpoints when exactly `true`. This does **not** enable session reporting on the Edge Agent. |
| `WRAPLINK_SESSION_AGENT_TOKEN` | Remote Edge Agent | unset | Separately provisioned per-agent bearer secret for disconnect polling and shared allocation mode. Do not reuse `NETWORK_CONTROL_SYNC_KEY`, `NETWORK_CONTROL_KEY`, or DNS registration tokens. |

The platform `.env.example` sets `WRAPLINK_NETWORK_SESSIONS_ENABLED=false`, and `compose.yml` explicitly forwards it to the Backend container. Leave it disabled until Backend migration `000094_network_sessions` is applied, agent-specific credential hashes are provisioned in `network_session_agent_credentials`, compatible Edge Agents are deployed, and end-to-end authorization and attribution are verified. Setting this flag alone does not populate Online Users or make disconnect operational. Recreate the Backend container after changing the flag. Never place per-agent bearer secrets in the shared platform `.env`.

**Production configuration (current safe state):**

```dotenv
# Wraplink/platform/.env
WRAPLINK_NETWORK_SESSIONS_ENABLED=false
```

```bash
# On the platform host, verify the value forwarded to Backend without printing other secrets.
docker compose -f compose.yml -f compose.prod.yml config --format json \\
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["services"]["backend"]["environment"].get("WRAPLINK_NETWORK_SESSIONS_ENABLED", "<missing>"))'
```

Expected output: `false`. Changing the platform `.env` alone does not update an already-running Backend container. When the rollout is approved, recreate only Backend and verify the value inside the running container; do **not** enable the flag as part of an Edge Agent-only upgrade. A merged and healthy SNI Edge Agent is necessary but not sufficient: Backend migrations, per-agent token provisioning, admin authorization, session attribution, and web UI must also be verified.

The agent's `WRAPLINK_SESSION_AGENT_TOKEN` belongs only in that individual agent host's `.env.local`; leave it absent or empty until its corresponding backend credential is provisioned. Legacy DNS registration and SNI forwarding do not require this token; shared allocation mode requires it.

## 3. Standalone Backend (`Wraplink/backend/config.yml`)

| Variable | YAML field | Meaning |
| --- | --- | --- |
| `APP_ENV` | app.environment | Runtime environment |
| `FRONTEND_URL` | app.frontend-url; cors.allowed-origins | Frontend URL and one allowed CORS origin |
| `DATABASE_URL` | database.url | PostgreSQL connection string |
| `JWT_SECRET` | security.jwt-secret | Signing key |
| `SECURE_COOKIES` | security.secure-cookies | Boolean, production true |
| `COOKIE_DOMAIN` | security.refresh-cookie-domain | Optional domain |
| `PAYMENTS_DEV_SETTLEMENT_KEY` | payments.dev-settlement-key | Development-only secret |
| `NETWORK_USAGE_INGEST_KEY` | network.usage-ingest-key | Usage reporting authentication |
| `NETWORK_CONTROL_SYNC_KEY` | network.control-sync-key | Control-plane shared key |
| `DNS_CONTROL_API_URL` | network.dns-control-url | DNS Control API base URL |
| `DNS_CONTROL_API_TOKEN` | network.dns-control-token | DNS Control client credential |
| `WRAPLINK_BOOTSTRAP_ADMIN_EMAIL`, `WRAPLINK_BOOTSTRAP_ADMIN_PASSWORD` | Read directly by Go loader | Optional admin bootstrap pair |

`BACKEND_TRUSTED_PROXIES` is not interpolated by the tracked standalone `config.yml`; `server.trusted-proxies` currently defaults to an empty list. Avoid assuming it takes effect without a separate configuration/rendering step.

## 4. Standalone DNS Control (`Wraplink/dns-control/config.yaml`)

| Variable | YAML field | Meaning |
| --- | --- | --- |
| `DNS_LISTEN` | dns.listen | DNS bind address |
| `DNS_UPSTREAM` | dns.upstream | Comma-separated upstream resolver list |
| `API_LISTEN` | api.listen | Management API listener |
| `DNS_CONTROL_API_TOKEN` | api.origin_ipv4_token | Backend bearer token for `POST /api/v1/dns/origin-ipv4` |
| `DNS_CONTROL_AGENT_TOKEN` | agent.token | Agent authentication secret |
| `WRAPLINK_BACKEND_URL` | backend.url | Backend reachable base URL |
| `NETWORK_CONTROL_SYNC_KEY` | backend.control_key | Must equal Backend key |
| `NODE_ID` | node.id | Unique node identity |
| `NODE_REGION` | node.region | Node region |
| `NODE_PUBLIC_IP` | node.public_dns[0] | Externally reachable DNS IP |
| `PARENT_DNS_CONTROL_TOKEN` | dns.parent_token (commented) | Optional parent DNS Control credential; only used if parent configuration is enabled |

The DNS Control Go loader currently uses `os.ExpandEnv`; **unset variables silently become empty**. Ensure all referenced values are present before starting.

## 5. Standalone Edge Agent (`Wraplink/edge-agent/config.yml`)

| Variable | YAML field | Meaning |
| --- | --- | --- |
| `EDGE_AGENT_ID` | agent.id | Unique agent ID |
| `EDGE_AGENT_REGION` | agent.region | Deployment region |
| `EDGE_PUBLIC_IP` | edge.addresses[0] | Advertised IP assigned to this host |
| `EDGE_SNI_CAPACITY` | agent.capacity.sni | SNI capacity |
| `EDGE_ROUTE_CAPACITY` | agent.capacity.route | Full Route capacity; 0 disables |
| `EDGE_SNI_ENABLED` | edge.sni.enabled | Enable SNI listener |
| `EDGE_SNI_LISTEN_ADDRESS` | edge.sni.listen_address | SNI bind address, e.g. 0.0.0.0:443 |
| `DNS_CONTROL_API_URL` | dns_control.url | DNS Control reachable API |
| `DNS_CONTROL_API_TOKEN` | dns_control.token | DNS Control API credential |
| `WRAPLINK_BACKEND_URL` | backend.url | Backend reachable API |
| `NETWORK_CONTROL_KEY` | backend.control_key | **Same value as Backend `NETWORK_CONTROL_SYNC_KEY`** |

For SNI-only nodes, use `EDGE_ROUTE_CAPACITY=0` and `backend.route_public_ips: []`. For Full Route, explicitly add dedicated route IPs in the YAML and provision them in Backend. Edge Agent validates missing referenced environment variables rather than silently substituting empty values.

| `WRAPLINK_DIAGNOSTICS_TOKEN` | diagnostics.token (only if configured as `${WRAPLINK_DIAGNOSTICS_TOKEN}`) | Optional secret for private diagnostics API; set `diagnostics.enabled: true` and keep listener on loopback | 

**Important:** The shipped Edge Agent `config.yml` has `diagnostics.enabled: false` and a literal empty `diagnostics.token`. Setting the environment variable alone does not enable the API. Generate a strong token (`openssl rand -hex 32`) only when enabling diagnostics; never expose port 9091 publicly.

**Naming caution:** central platform optional edge variables (`EDGE_ID`, `EDGE_REGION`, `EDGE_ADDRESSES`, `EDGE_SNI_LISTEN`) are **not** the same names as standalone Edge Agent's `EDGE_AGENT_ID`, `EDGE_AGENT_REGION`, `EDGE_PUBLIC_IP`, `EDGE_SNI_LISTEN_ADDRESS`.

## DNS query reporting and persistent spool

DNS query reporting is **opt-in**. The Backend ingestion endpoint (Backend PR #86), DNS-Control reporting and persistence (PRs #41 and #43), Admin UI (Web PRs #81 and #85), and Platform persistent spool (PR #38) are merged. Deploy the compatible images and apply the Backend migration before enabling reporting.

| Variable | Default in platform Compose | Purpose |
| --- | --- | --- |
| `WRAPLINK_DNS_QUERY_REPORT_ENABLED` | `false` | Enable asynchronous DNS query reporting to Backend; only active when Backend and DNS node registration are configured |
| `WRAPLINK_DNS_QUERY_SPOOL_DIR` | `/var/lib/wraplink/dns-query-spool` | Disk directory used for batch persistence; central Compose sets this automatically |
| `WRAPLINK_DNS_QUERY_SPOOL_MAX_BYTES` | `67108864` (64 MiB) | Maximum retained batch payload bytes; must be a positive integer |

`compose.dns.yml` mounts the **`dnsqueryspool` named volume** at `/var/lib/wraplink/dns-query-spool`. This volume survives container recreation, but **not** `docker compose down -v` or explicit volume removal. Do not mount the spool on ephemeral container storage. Confirm that the DNS-Control process can write to the directory before enabling reporting.

To opt in after rollout, set `WRAPLINK_DNS_QUERY_REPORT_ENABLED=true` in the platform `.env` and recreate DNS-Control. To inspect the mount without printing secrets, run:

```bash
docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml config --quiet
docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml ps dns-control
docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml logs --tail=100 dns-control
docker volume ls --filter name=dnsqueryspool
```

A persisted batch is replayed after a restart with its original event IDs; Backend must deduplicate those IDs. This is **not** a guarantee that every DNS request survives a crash: events still in the bounded memory channel have not yet reached disk. Long outages may fill both the spool and memory queue. Monitor `delivered`, `failed_batches`, `dropped`, `pending` logs and disk capacity. See [DNS-Control query reporting operations](https://github.com/Wraplink/dns-control/blob/main/docs/dns-query-reporting-operations.md).

## 6. Operator checks

```bash
# Verify Compose structure without dumping resolved secret values
docker compose -f compose.yml -f compose.prod.yml config --quiet

# Check that variables are set without displaying their values
for key in NETWORK_CONTROL_SYNC_KEY DNS_CONTROL_API_TOKEN DNS_CONTROL_AGENT_TOKEN; do
  if grep -Eq "^$key=.+$" .env; then echo "$key: present"; else echo "$key: missing/empty"; fi
done
```

For standalone services, verify `.env.local` is passed with Compose `env_file`, use `chmod 600 .env.local`, and inspect startup logs for missing variables, auth failures, invalid node IPs, and TLS errors. For remote nodes, `http://backend:7080` and `http://dns-control:8080` are Docker-only names and **will not resolve** outside the central Compose network.

See [new Edge Agent setup](https://github.com/Wraplink/edge-agent/blob/main/docs/new-agent-setup.md) and [new DNS Control setup](https://github.com/Wraplink/dns-control/blob/main/docs/new-dns-control-setup.md).


## DNS query reporting rollout verification

DNS query reporting must be enabled only after the Backend ingestion migration and API, the DNS-Control reporting worker, and the Admin DNS Queries page are deployed. The reporting, persistence/retry, Backend, Web, and Platform PRs are merged; production deployment and migration verification remain required.

1. Keep `WRAPLINK_DNS_QUERY_REPORT_ENABLED=false` while deploying the Backend ingestion migration and checking Backend health.
2. Deploy DNS-Control with the persistent `dnsqueryspool` volume. Confirm the directory is writable by the DNS-Control container user; preserve the volume across container recreations.
3. Enable reporting for one controller only, then issue an ordinary DNS query and a query for a managed domain. Verify both DNS responses succeed.
4. In Admin → Network → DNS Queries, verify that both queries appear with the expected controller, query name, response code, and resolution mode. Check managed/unmanaged filtering, search, pagination, and registering an unmanaged domain into the managed list.
5. Check `docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml logs --tail=200 dns-control` for `dns query reporting stats`. Verify `delivered` increases and `pending` returns toward zero. Investigate `dropped` or `failed_batches` growth.
6. In staging, temporarily interrupt Backend ingestion, issue queries, and verify persisted JSON batches appear in the spool. Recreate only the DNS-Control container **without removing volumes**, restore Backend, and verify replay delivers the original event IDs without duplicate history rows.
7. Confirm that HTTP 401/403 failures retain batches for retry, that authorization recovery replays them, and that corrupt batches are quarantined as `.json.corrupt` for operator review.
8. Roll out to other controllers only after the single-controller checks pass. Monitor both logical spool quota and actual filesystem free space.

Do not use `docker compose down -v` during a recovery test. DNS query reporting is best-effort for events still in memory: a forced crash can lose events not yet persisted.

### Production activation and rollback

From the Platform checkout on the production host, use the existing deployment process to update Backend, DNS-Control, Web, and Compose **while reporting is still disabled**. Do not treat a successful GitHub merge as proof that the production containers have been updated.

Before enabling reporting, validate the effective Compose configuration without exposing resolved secrets:

```bash
docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml config --quiet
docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml ps backend dns-control web
docker volume ls --filter name=dnsqueryspool
docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml logs --tail=100 backend dns-control
```

Confirm that the Backend DNS query migration has been applied, the DNS controller is registered, the control key matches, and the DNS-Control container can write to its spool mount. Then set `WRAPLINK_DNS_QUERY_REPORT_ENABLED=true` in the production `.env` and recreate **only** the DNS-Control service with `bash scripts/deploy.sh dns`. Do not use `docker compose down -v`.

If ingestion errors, unexpected drops, or storage pressure occur, set `WRAPLINK_DNS_QUERY_REPORT_ENABLED=false` and recreate DNS-Control. **Preserve the `dnsqueryspool` volume** and investigate before re-enabling. Disabling reporting stops new capture; it does not by itself delete persisted batches. Never publish `docker compose config` output, environment values, or HTTP authorization headers in incident logs.


## Authentication sessions and refresh-cookie troubleshooting

For the same-origin production site, set `APP_ENV=production`, `FRONTEND_URL=https://wraplink.ir`, `SECURE_COOKIES=true`, and leave `COOKIE_DOMAIN=` blank. The current Backend issues host-only `wraplink_refresh` and `wraplink_remember_device` HttpOnly cookies, `SameSite=Lax`, `Path=/api/v1/auth`; Secure follows `SECURE_COOKIES`. A selected **Remember this device** option persists cookies; otherwise the refresh cookie is a browser-session cookie. Access tokens last 15 minutes and refresh sessions have a 720-hour configured TTL. Do not put refresh tokens in browser storage or logs.

The browser calls same-origin `/api/v1/auth/refresh` through Next.js (`BACKEND_INTERNAL_URL=http://backend:7080`). A `401` from this endpoint can mean the cookie was absent, expired, invalid, revoked or reused after rotation. A `401` on protected `/api/v1/admin/network/domains` is expected without a valid access token. Backend replay detection intentionally revokes a refresh-token family; do not disable it.

Inspect Chrome DevTools → Network → `/api/v1/auth/refresh`: confirm whether the **Cookie header contains the cookie name** `wraplink_refresh` (never copy its value), whether the response sets or clears it, and whether login has just succeeded. A missing cookie points to browser cookie scope, persistence or proxy delivery; a present cookie with `401` requires checking session revocation/expiry and server logs. Backend administrator bootstrap password changes revoke existing sessions. Re-login is expected after such a change.

Safe production checks (do not print the environment or cookie/token values):

```bash
docker compose -f compose.yml -f compose.prod.yml config --quiet
docker compose -f compose.yml -f compose.prod.yml exec -T backend sh -c '
  [ "$APP_ENV" = production ] && echo "APP_ENV: production" || echo "WARNING: APP_ENV is not production"
  [ "$SECURE_COOKIES" = true ] && echo "SECURE_COOKIES: enabled" || echo "WARNING: SECURE_COOKIES not true"
  case "$FRONTEND_URL" in https://*) echo "FRONTEND_URL: HTTPS" ;; *) echo "WARNING: FRONTEND_URL not HTTPS" ;; esac
'
```

If login succeeds but refresh immediately fails, inspect browser request/response cookie metadata and backend session records before changing any security setting. Do not publish raw `Cookie`, `Set-Cookie`, `Authorization`, JWT secrets, or database token hashes. Web PR #99 adds redirect handling for rejected refresh sessions; it does not itself repair missing cookies or revoked backend sessions.

## Control API access for multiple Edge Agents

| Variable | Host | Purpose |
| --- | --- | --- |
| `EDGE_AGENT_ALLOWED_IPS` | Central platform | Comma-separated public **egress IPv4** addresses authorized to reach both API HTTPS vhosts; takes precedence over legacy setting. |
| `EDGE_AGENT_ALLOWED_IP` | Central platform | Legacy single IPv4 fallback, used only if plural setting is empty. |
| `DNS_CONTROL_AGENT_TOKEN` | DNS Control and Edge Agent | Dedicated agent registration secret; configure the same expected value on both sides. |
| `DNS_CONTROL_API_TOKEN` | Backend and DNS Control | Shared bearer credential scoped to the origin IPv4 endpoint. |
| `LE_EMAIL` | Central platform (certificate issuance) | Let's Encrypt contact email, needed when running `setup-control-api.sh` without `--skip-certbot`. |

For example, in the central platform's private `.env`:

```dotenv
EDGE_AGENT_ALLOWED_IPS=185.194.190.84,185.194.191.11
```

After editing, export variables from `.env` and run `./scripts/setup-control-api.sh --skip-certbot` on the central platform host if the control API certificate already exists. This regenerates both Nginx API vhosts, validates configuration, and reloads Nginx. Review the generated `allow` and `deny all` directives and test agent registration from each allowed source IP. Do not commit real tokens, expose either API without access controls, or assume a source IP allowlist replaces token authentication. See [README](../README.md#multi-edge-control-api-allowlist).

## Optional agent-based origin DNS resolution (experimental)

**Availability:** requires compatible, tested versions of DNS Control
(PR #47) and Edge Agent (PR #70). This feature is opt-in and is not
enabled by simply setting an environment variable. Do not enable in
production until CI and authenticated integration tests pass.

| Variable / setting | Component | Default | Purpose |
| --- | --- | --- | --- |
| `DNS_ORIGIN_AGENT_TOKEN` | DNS Control and designated Edge Agent | Unset | Unique shared bearer secret, minimum 32 characters; provision separately on both hosts |
| `dns.origin_agent_url` | DNS Control `config.yaml` | Unset | Comma-separated HTTPS origins; no path, query, or credentials |
| `dns.origin_agent_token` | DNS Control `config.yaml` | Unset | `"${DNS_ORIGIN_AGENT_TOKEN}"`; used only when origin agent URL is configured |
| `origin_dns.enabled` | Edge Agent `config.yml` | `false` | Start optional authenticated DNS wire endpoint |
| `origin_dns.listen_address` | Edge Agent `config.yml` | `127.0.0.1:9092` | Private HTTP listener by default; native TLS supports direct restricted HTTPS |
| `origin_dns.token` | Edge Agent `config.yml` | Empty | Set to `"${DNS_ORIGIN_AGENT_TOKEN}"` when enabled |
| `edge.origin_dns_mode` | Edge Agent `config.yml` | `local` | `local` uses agent upstream DNS; `dns_control` asks DNS Control for SNI origin IPv4 |
| `edge.upstream_dns` | Edge Agent `config.yml` | Public resolver list | Must be independent of WrapLink managed DNS; agent origin endpoint uses outbound TCP/53 |

**Standalone DNS Control example** (`config.yaml`, under `dns:`):

```yaml
  origin_agent_url: "https://edge-resolver.example.com"
  origin_agent_token: "${DNS_ORIGIN_AGENT_TOKEN}"
```

**Designated origin-resolver Edge Agent example** (`config.yml`):

```yaml
origin_dns:
  enabled: true
  listen_address: "127.0.0.1:9092"
  token: "${DNS_ORIGIN_AGENT_TOKEN}"
```

**SNI proxy agent example** (`config.yml`, under `edge:`):

```yaml
  origin_dns_mode: dns_control
```

The DNS Control API's origin lookup can delegate to **one statically
configured** agent, not automatically to the domain's allocated agent.
Use native TLS on supported Edge Agent versions, or a restricted TLS reverse proxy for legacy HTTP listeners. Keep plaintext listeners private. Agent resolution errors and NXDOMAIN do not fall back
to local DNS when delegation is enabled. Ordinary DNS clients retain
their normal policy and entitlement behavior.

**Central platform caveat:** `Wraplink/platform/.env` values are not
automatically injected into every service. DNS Control must have the
token passed in its Compose `environment` or `env_file`, and its
actual mounted YAML must include the `origin_agent_*` fields.
The central platform Compose wiring is not included in these
documentation-only changes. Never assume uncommenting an example
variable enables the feature on the embedded DNS Control container.

Generate the secret using `openssl rand -hex 32` and distribute it
securely. Do not reuse the DNS Control registration/API token, Backend
control key, or network session agent token. Do not put a per-agent
secret in a shared central environment unless the central DNS Control
service specifically needs that designated agent's credential.

Rollout and rollback procedures:
[DNS Control setup](https://github.com/Wraplink/dns-control/blob/main/docs/new-dns-control-setup.md)
and [Edge Agent setup](https://github.com/Wraplink/edge-agent/blob/main/docs/new-agent-setup.md).


### Origin DNS delegation to Edge Agent

`DNS_ORIGIN_AGENT_URL` and `DNS_ORIGIN_AGENT_TOKEN` are explicitly forwarded by the platform Compose `dns-control` service. Set the value to one or more comma-separated reachable agent **base URLs**, not endpoint paths (multiple URLs require upgraded DNS Control); DNS Control appends `/api/v1/dns/resolve`. The token must match every configured Edge Agent's private origin DNS token, not registration or API credentials. Leave the URL empty to retain DNS Control's local upstream resolution. With a configured URL, origin-agent failures return errors rather than silently falling back to local DNS.

Do not expose the agent's origin DNS listener to the public internet without network access controls and authentication. Rotate any token exposed in logs or chats on both hosts. To verify configuration without printing secrets:

```bash
docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml config --format json | python3 -c 'import json,sys; e=json.load(sys.stdin)["services"]["dns-control"]["environment"]; print("Origin URL:", e.get("DNS_ORIGIN_AGENT_URL") or "disabled"); print("Origin token configured:", bool(e.get("DNS_ORIGIN_AGENT_TOKEN")))'
```

After ensuring the agent endpoint is reachable, recreate DNS Control with `docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml up -d --no-deps --force-recreate dns-control` and test `POST /api/v1/dns/resolve-records`. The DNS Control container may not include a shell; use Compose config or `docker inspect` for diagnostics.


## Edge usage reporting

Set `EDGE_USAGE_OUTBOX_DIR=/var/lib/edge-agent/usage` and set the edge host's
`NETWORK_USAGE_INGEST_KEY` to the central Backend's usage ingestion secret.
The edge Compose service mounts a persistent volume at the outbox path.
Rebuild the Edge Agent after updating its image and configuration. SNI must
be enabled on the agent. In the default mode, measurements are queued when a
proxied session ends. The sender retries from the durable outbox.

For Full Route, set `EDGE_ROUTE_USAGE_ENABLED=true` on a dedicated route edge
after applying Backend migration `000102` and upgrading Backend. Keep the
outbox and usage key configured. The agent samples forwarding counters every
10 seconds. Backend can reject intervals that cross an entitlement change.
Check the edge logs for collection and delivery failures.

### Shared quota enforcement

- Set `WRAPLINK_SNI_SHARED_QUOTA=true` on SNI edges to use the shared allowance ledger. Keep an HTTPS Backend URL, a per-agent session token, and a persistent usage outbox.
- Set `WRAPLINK_ROUTE_SHARED_QUOTA=true` on Full Route edges. Enable shared allocations and configure the protected route IP inventory. Set `EDGE_ROUTE_USAGE_ENABLED=false` and disable local OUTPUT DNAT. Full Route quotas count admitted IP packet bytes, including headers and retransmissions.
- Enable `WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA=true` on Backend and DNS Control after the legacy listener and outbox drain. This rejects legacy allocation requests and unreserved edge usage reports. Keep the legacy ingress fence in place through cutover and rollback.

Apply Backend migrations through at least 129 first. Follow the [Edge Proxy cutover and recovery procedure](edge-proxy.md#full-route-staging-and-upgrade-order).

## Edge Proxy deployment

Set the Backend flags on the central host and the node configuration on each Proxy host. Apply Backend migrations through 150 before enabling Proxy. Follow the [session-only cutover](edge-proxy.md#session-only-cutover) and remove retired development logins and credential switches.

| Central Backend variable | Purpose |
| --- | --- |
| `WRAPLINK_PROXY_ENABLED` | Enables Proxy routes and node authentication. Defaults to `false`. |
| `WRAPLINK_PROXY_NODE_TOKENS` | JSON object mapping each node ID to its unique token of at least 32 characters. In a Compose `.env`, use a single-quoted JSON value such as `'{"proxy-fra-01":"REPLACE_WITH_A_UNIQUE_NODE_SECRET"}'`. |
| `WRAPLINK_NETWORK_SESSIONS_ENABLED` | Enables live session reporting and administrator disconnect. Set to `true` for a verified Proxy rollout. |
| `NETWORK_CONTROL_SYNC_KEY` | Must match `EDGE_PROXY_NETWORK_CONTROL_KEY` on the node. |

Put these settings in the Proxy host’s Platform `.env`:

| Variable | Purpose and default |
| --- | --- |
| `EDGE_PROXY_IMAGE` | Image tag or registry digest. Defaults to `wraplink-edge-proxy:local` for local builds. Set an approved image before using `--image`. |
| `EDGE_PROXY_SOURCE` | Local build context relative to Platform, default `./services/edge-proxy`. |
| `EDGE_PROXY_ENV_FILE` | Private node environment file, default `.env.proxy`. Relative paths are resolved from the Compose file. |
| `EDGE_PROXY_TLS_DIR` | Required host directory with `fullchain.pem` and `privkey.pem`, readable by container UID 10001. |
| `EDGE_PROXY_SOCKS_PORT`, `EDGE_PROXY_HTTPS_PORT` | Host ports for TLS SOCKS5 and HTTPS CONNECT, default `1080` and `8443`. Advertise the same ports in Backend’s `network.proxy-nodes` configuration. |

Export `EDGE_PROXY_PROJECT_NAME` in the shell before calling the deploy script. It defaults to `wraplink-proxy`. Keep the project name stable across upgrades and rollback to preserve the node’s accounting volume.

Set the following in the file selected by `EDGE_PROXY_ENV_FILE`, using `config/edge-proxy.env.example` as a starting point:

| Variable | Purpose and default |
| --- | --- |
| `EDGE_PROXY_IP_AUTH_ENABLED` | Mandatory on every listener. Base Compose sets true. The standalone binary rejects false. |
| `EDGE_PROXY_NODE_ID`, `EDGE_PROXY_REGION` | Unique node identity matching the Backend token map, and its reporting region. |
| `EDGE_PROXY_AUTH_TOKEN` | This node’s token from the Backend map. |
| `EDGE_PROXY_BACKEND_URL` | Reachable HTTPS Backend base URL trusted by the container. |
| `EDGE_PROXY_NETWORK_CONTROL_KEY` | Backend control synchronization key for policy retrieval. |
| `EDGE_PROXY_DNS_ADDRESS` | Trusted origin resolver as a numeric IP and port. Use brackets around IPv6. |
| `EDGE_PROXY_MAX_CONNECTIONS` | Combined listener connection limit, default `1000`. |
| `EDGE_PROXY_DIAL_TIMEOUT`, `EDGE_PROXY_HANDSHAKE_TIMEOUT` | Destination dial timeout and client negotiation timeout, each defaulting to `10s`. |

Compose sets the container listener addresses, TLS paths, and persistent spool path. See the [installation and rollback guide](edge-proxy.md#install-and-verify-in-staging).

### Deploying DNS over TLS

Set `DNS_TLS_CERT_DIR=/etc/wraplink/dns-tls` in the platform .env to opt in to DoT when running `bash scripts/deploy.sh dns`, `dev`, or `prod`. The prod mode also includes compose.dns.yml when DoT is enabled. Leave the directory unset to preserve the existing deployment behavior. Edge Agent and Edge Proxy modes ignore this setting. Manual Compose commands must still include compose.dns.yml and compose.dot.yml alongside the appropriate base files.

The directory must contain fullchain.pem and privkey.pem readable by the DNS container UID 10001. Renew or replace both files in that directory; the DNS server checks for changes on new TLS handshakes at most once per minute. Do not mount only individual PEM files or rely on symlinks pointing outside the mounted directory.

After deployment, verify the tcp-tls listener startup log and run `kdig @YOUR_DNS_IP -p 853 +tls +timeout=5 +retry=0 ea.com A` from an entitled client. For authenticated TLS, also use +tls-ca and +tls-hostname with the actual certificate hostname.

## Shared allocation mode (opt-in)

| Variable | Services | Default / requirement |
| --- | --- | --- |
| `WRAPLINK_SHARED_ALLOCATIONS_ENABLED` | Backend, DNS Control, Edge Agent | `false`; enable together during coordinated migration |
| `WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED` | DNS Control | Must be `true` in shared mode |
| `WRAPLINK_SESSION_AGENT_TOKEN` | Edge Agent | Individual backend bearer credential required in shared mode even if disconnect polling is disabled |

Standalone services load `.env.local`; central Compose forwards the shared flag from `.env`. Keep the existing control keys and DNS registration credentials. See [migration](shared-allocations-migration.md).

### Gaming DNS resolver pool

Set `DNS_GAMING_EDGE_URLS` to comma-separated trusted HTTPS origins, for example `https://edge1.example.com:9092,https://edge2.example.com:9092`. Compose forwards it to DNS Control. Each origin must expose the authenticated DNS wire endpoint and share the configured `DNS_ORIGIN_AGENT_TOKEN` (minimum 32 characters). The pool is separate from the registered SNI address pool. No local DNS fallback is used for Gaming queries when the configured pool fails. Follow the [staged rollout](gaming-dns-rollout.md) for Backend, Edge Agent, DNS Control and Web. This does not provide arbitrary UDP forwarding.

### Native Edge Agent HTTPS deployment

With Edge Agent PR #74 or later deployed, use native `origin_dns.tls.enabled: true`, certificate and key paths, and `origin_dns.allowed_ips` with the actual DNS Control egress addresses. Mount the certificate directory read-only using the Edge Agent `docker-compose.tls.yml` overlay. Configure trusted hostname certificates and restrict TCP/9092 at the edge firewall. No Nginx is needed on standalone DNS Control or native TLS edge nodes. Existing central Platform Nginx is unchanged. See the [Edge Agent setup guide](https://github.com/Wraplink/edge-agent/blob/main/docs/new-agent-setup.md). Never send the shared token over public plaintext HTTP. For Cloudflare DNS-01 issuance, renewal and platform configuration, see [Cloudflare DNS-01 for edge origin resolvers](control-api-https.md#cloudflare-dns-01-for-edge-origin-resolvers).

Both origin pools support round-robin, failover and cooldown with the multi-origin DNS Control release. Developer retains managed DNS policies; Gaming defaults to ordinary resolution for unmatched domains. The backend strategy selects dynamic SNI only for unmatched Gaming names under Hijack All. Explicit policies take precedence. EDGE_GAMING_DYNAMIC advertises capability only. No strategy environment variable is needed. Gaming uses the general pool when its dedicated pool is empty.

### Accounting rollout

See [upgrade, preflight and recovery](bandwidth-accounting.md). Keep existing
values when upgrading. The deployment script checks the effective Compose
environment and the agent checks the rendered YAML and journal directory.

| Setting | Default | Scope |
|---|---|---|
| WRAPLINK_HOLD_ALERT_AGE | 15m | Backend, whole positive minutes or hours overdue |
| WRAPLINK_HOLD_ALERT_COUNT | 10 | Backend, positive unresolved count |
| WRAPLINK_SLACK_WEBHOOK_URL | empty | Optional delivery, monitor logs if empty |
| WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA | false | Edge first, then Backend and DNS Control |
| WRAPLINK_SNI_SHARED_QUOTA / WRAPLINK_ROUTE_SHARED_QUOTA | false | Independent edge staging flags, strict enables all active services |
| EDGE_ROUTE_USAGE_ENABLED | false | Legacy route drain only |
| EDGE_USAGE_OUTBOX_DIR | empty | Shared mode derives /var/lib/edge-agent/usage, explicitly set this for legacy |
| EDGE_AGENT_CONFIG | ./config/edge-agent.yml | Preserve existing YAML, opt in to ./config/edge-agent-metered.yml for environment-driven listeners |
| EDGE_SNI_ENABLED / EDGE_GAMING_DYNAMIC | false | Metered template, enable dynamic only on Gaming SNI hosts |
| EDGE_ADDRESSES / EDGE_SNI_LISTEN | 127.0.0.1 / 127.0.0.1:8443 | Replace with advertised addresses and listener |
| EDGE_SNI_CAPACITY / EDGE_ROUTE_CAPACITY | 100 / 0 | Match provisioned services |
| EDGE_ROUTE_PUBLIC_IPS | empty | Comma-separated dedicated IPs including undrained addresses |
| DNS_CONTROL_API_URL / WRAPLINK_BACKEND_URL | empty | Edge HTTPS endpoints |
| EDGE_ID / EDGE_REGION | edge-local-01 / local in example | Keep registered identity and region |
| NETWORK_CONTROL_SYNC_KEY | generated on fresh install | Matching control secret mapped to NETWORK_CONTROL_KEY on edges |
| NETWORK_USAGE_INGEST_KEY | generated on fresh install | Same secret on Backend and legacy reporters |
| DNS_CONTROL_AGENT_TOKEN | generated on fresh install | DNS registration secret |
| WRAPLINK_NETWORK_SESSIONS_ENABLED / WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED / WRAPLINK_SHARED_ALLOCATIONS_ENABLED | false | Enable all three before strict |
| WRAPLINK_SESSION_AGENT_TOKEN | empty | Unique registered bearer token per edge |

## Office map (Web build arguments)

| Variable | Default | Purpose |
| --- | --- | --- |
| `NEXT_PUBLIC_OFFICE_MAP_LATITUDE` | empty | Decimal latitude, -85 to 85 |
| `NEXT_PUBLIC_OFFICE_MAP_LONGITUDE` | empty | Decimal longitude, -180 to 180 |
| `NEXT_PUBLIC_OFFICE_MAP_ZOOM` | 17 | Map zoom, clamped to 3–19 |

Optional public values passed from platform `.env` through `web.build.args` to the Web Dockerfile. Both coordinates must be valid to render the iframe. Rebuild and recreate Web after changes; see [office map deployment and troubleshooting](../README.md#office-location-map-openstreetmap).
