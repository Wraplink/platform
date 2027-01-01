# Wraplink Platform

Start with the [unified release approval checklist](docs/finance-crypto-production-upgrade-rehearsal.md). See the [secure database rehearsal toolkit](docs/financial-rehearsal.md) for read-only inspection, backup, sanitization and offline recovery tests.

Central Docker Compose orchestration for [Web](https://github.com/Wraplink/web), [Backend](https://github.com/Wraplink/backend), [DNS Control](https://github.com/Wraplink/dns-control), the optional privileged [Edge Agent](https://github.com/Wraplink/edge-agent), and [Edge Proxy](https://github.com/Wraplink/edge-proxy). PostgreSQL 17 is used for the backend.

## Quick start (development)

Requires Docker Engine with Docker Compose v2, Git, Python 3 and free ports 53/3000/5432/7080/8080. On Debian 13, port 53 may already be occupied by a local resolver; check with `sudo ss -lntup | grep ':53 '`.

```bash
git clone https://github.com/Wraplink/platform.git
cd platform
bash scripts/checkout.sh
bash scripts/init-env.sh
# Check .env values, especially NODE_PUBLIC_IP
bash scripts/deploy.sh dev
docker compose -f compose.yml -f compose.dev.yml -f compose.dns.yml ps
```

Web: http://localhost:3000; backend http://localhost:7080. Public DNS forwards UDP/TCP 53 to DNS Control (development only as configured).

`scripts/checkout.sh` clones or fast-forward updates Backend, DNS Control, Edge Agent, Edge Proxy and Web under `services/` (ignored by Git). For a single-host production deployment run:

```bash
# Set APP_ENV=production, SECURE_COOKIES=true,
# FRONTEND_URL=https://wraplink.ir in .env
bash scripts/deploy.sh prod
bash scripts/deploy.sh dns
```

Production publishes Web, Backend and the DNS API on loopback, but DNS port 53 publicly. Nginx is included in production Compose for TLS offload and forwards requests to Web over the private Docker network. Before the first production start, obtain a certificate using `bash scripts/issue-cert.sh wraplink.ir ops@example.com` (replace with your actual email), and ensure the domain points to the server and TCP port 80 is reachable. Nginx will fail to start without certificate files. The current configuration targets `wraplink.ir`; adjust the Nginx configuration and certificate issuance for additional hostnames. Automate certificate renewal and Nginx reload before production use. Do not publicly expose the backend control APIs or DNS API. Review ACLs, firewall, TLS, backups, and secrets before internet exposure. Production is a **starting configuration, not a hardened, fully tested production deployment**.

### Restricted-network outbound proxy (Debian 13)

For a persistent SSH SOCKS5 tunnel and separate configuration of **APT**, **Git**, **Docker image builds**, **Docker daemon pulls**, and runtime containers, see the [outbound proxy runbook](docs/proxy.md). The runbook includes the unprivileged `wraplink` systemd service, SSH host-key verification, restart diagnostics, proxy security, and rollback steps. Docker daemon pulls need separate proxy configuration; SOCKS5 is supported on the tested host, with an HTTP CONNECT bridge as a compatibility fallback.

### DNS Control deployment

Run `bash scripts/deploy.sh dns` on the central host after the backend is running. It loads `compose.yml` and `compose.dns.yml` and starts only DNS Control. The existing private Docker network and `dnsqueryspool` volume are shared with the central project. Development loads the DNS file automatically through `bash scripts/deploy.sh dev`.

Use all three files when inspecting or stopping the entire production stack:

```bash
docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml ps
```

### DNS over TLS

To publish the optional TCP/853 listener, set `DNS_TLS_CERT_DIR` in the
Platform `.env` to an absolute directory containing readable
`fullchain.pem` and `privkey.pem` files for the resolver hostname.
Use files or links whose targets are accessible inside that directory.
The DNS Control container runs as UID `10001`.

```bash
docker compose -f compose.yml -f compose.prod.yml -f compose.dns.yml -f compose.dot.yml \
  up -d --build --no-deps dns-control
```

Allow inbound TCP/853. Include `compose.dot.yml` in future DNS Control
redeployments while DoT is enabled. Restart DNS Control after replacing
the certificate files. In OPNsense's DNS over TLS rule, set the server IP,
port `853`, and **Verify CN** to the certificate hostname.

### Edge host

Do not start Edge Agent unless its public IPs, routes, nftables privileges and network boundaries are configured. A different host requires its own checkout of this repository, environment file, and `bash scripts/deploy.sh edge`. Edit `config/edge-agent.yml` for actual addresses and routing capacities; `WRAPLINK_BACKEND_URL` and `DNS_CONTROL_API_URL` must be externally reachable private or TLS endpoints.

### Edge Proxy hosts

Follow the [Edge Proxy installation guide](docs/edge-proxy.md#install-and-verify-in-staging) to configure a dedicated Proxy host. Run `bash scripts/checkout.sh` to populate `services/edge-proxy` for local builds. Review and pin the approved source revision before deployment.

| Command | Deployment |
| --- | --- |
| `bash scripts/deploy.sh proxy` | Local build, TLS listeners |
| `bash scripts/deploy.sh proxy --http` | Local build, including PS5 HTTP Proxy |
| `bash scripts/deploy.sh proxy --image` | Approved registry image, TLS listeners |
| `bash scripts/deploy.sh proxy --image --http` | Approved registry image, including PS5 HTTP Proxy |

HTTP is opt-in and defaults to loopback. Apply Backend migrations through 129 and verify IP authorization before exposing the HTTP port. PS5 users enter the advertised public IPv4 and HTTP port after connecting in the dashboard. Keep the same Compose project and accounting volume across upgrades. See the [HTTP listener configuration and rollback guide](docs/edge-proxy.md#enable-the-http-listener).

### Configuration and secrets

Only `.env.example` is committed. Run `bash scripts/init-env.sh` once to generate random local credentials; it refuses to overwrite existing `.env`. Do not commit `.env`, change credentials on shared installations, and enforce access controls and backups. `PAYMENTS_DEV_SETTLEMENT_KEY` is intentionally empty by default. Backend requires `SECURE_COOKIES=true` for production; configure TLS ingress accordingly.

Database migrations run through a one-shot `migrate/migrate` container before backend startup. Migration errors block startup. Avoid concurrent deploy migrations. Persistent PostgreSQL data uses the `pgdata` named volume.

Web uses same-origin browser requests and `BACKEND_INTERNAL_URL=http://backend:7080` for server-side proxying. It is **not** a browser-accessible address.

### Authentication session configuration

For production HTTPS, configure `APP_ENV=production`, `FRONTEND_URL=https://wraplink.ir`, `SECURE_COOKIES=true`, and leave `COOKIE_DOMAIN=` blank for same-origin host-only refresh cookies. The backend currently does not apply `COOKIE_DOMAIN` to its auth cookie writers; do not assume changing it enables cross-subdomain cookies. See [authentication refresh-cookie troubleshooting](docs/environment-variables.md#authentication-sessions-and-refresh-cookie-troubleshooting) for cookie scope, expiry, safe checks and handling `401 authentication required` errors. Never log or paste refresh-cookie values.

### Bootstrap the initial administrator

The backend already implements administrator bootstrap in `internal/bootstrap/admin.go`, invoked from `cmd/api/main.go` after database initialization. Compose's backend service loads `.env` using `env_file: .env`. Configure **both** values in your local `.env` (never commit it):

```dotenv
WRAPLINK_BOOTSTRAP_ADMIN_EMAIL=admin@example.com
WRAPLINK_BOOTSTRAP_ADMIN_PASSWORD=REPLACE_WITH_A_UNIQUE_16_PLUS_CHARACTER_SECRET
```

The email must be valid; the password must contain **16–1024 characters**. The example is a placeholder, not a usable password. `scripts/init-env.sh` leaves both fields empty and does **not** create an administrator by default. Set them explicitly, then recreate the backend so it receives the updated environment:

```bash
docker compose -f compose.yml -f compose.prod.yml up -d --no-deps --force-recreate backend
docker compose -f compose.yml -f compose.prod.yml logs --tail=100 backend | grep -E 'initial administrator created|bootstrap administrator reconciliation completed|failed to bootstrap administrator|failed to load configuration'
```

On first creation, look for `initial administrator created`. For an already-existing admin account, look for `bootstrap administrator reconciliation completed`. An empty grep result does **not** prove success; inspect full backend logs and container status. Verify the account in PostgreSQL **without exposing credentials**:

```bash
docker compose -f compose.yml -f compose.prod.yml exec -T postgres sh -c \
  'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT u.email, u.account_status, u.email_verified, (a.user_id IS NOT NULL) AS is_access_admin FROM users u LEFT JOIN access_admins a ON a.user_id=u.id WHERE u.email=\x27admin@example.com\x27;"'
```

Replace `admin@example.com` in the SQL with your configured email. This checks the database role, not whether browser login succeeds; test login separately. The bootstrap creates grants in `access_admins`, `payment_review_admins`, and `discount_admins` for a new user. It **will not promote** an existing ordinary user. For an existing bootstrap administrator, the configured password is checked at each backend startup; if changed, the password is reset and active sessions are revoked. **After verifying first-time provisioning, clear both variables from `.env` and recreate the backend again** to prevent an environment-stored bootstrap password from continually controlling that account. Keep a secure recovery procedure for administrator access.

### Limitations requiring site-specific configuration

- The DNS node advertises `NODE_PUBLIC_IP`; the default `127.0.0.1` is only appropriate for local testing.
- DNS Control needs a securely shared agent token; ensure Edge Agent uses the matching dedicated `DNS_CONTROL_AGENT_TOKEN` on the edge host. `DNS_CONTROL_API_TOKEN` is shared by Backend and DNS Control for automatic Full Route IPv4 lookups.
- Real Edge Agent full-route forwarding requires assigning IP addresses to the host and configuring capacities/routes correctly.
- Production app readiness, live external DNS behavior, TLS proxying, NAT/iptables/nftables interactions and end-to-end smoke tests must be verified on the actual servers.

### HTTPS / TLS offload

See the [Cloudflare DNS and central TLS setup guide](docs/cloudflare-dns-tls.md) for DNS records, SSL/TLS mode, Let's Encrypt HTTP-01 and optional DNS-01 issuance, renewal and verification.

Nginx publishes TCP 80/443, redirects normal HTTP traffic to HTTPS, and proxies requests to the Web container. The Go backend remains internal behind Next.js. Certificate files are mounted from `./letsencrypt`; obtain the initial certificate *before* `bash scripts/deploy.sh prod`:

```bash
bash scripts/issue-cert.sh wraplink.ir admin@example.com
bash scripts/deploy.sh prod
bash scripts/deploy.sh dns
```

The issuance script uses a standalone ACME HTTP-01 challenge and needs exclusive access to port 80. Stop other port-80 listeners first. Renew certificates with Certbot and reload Nginx (`docker compose -f compose.yml -f compose.prod.yml exec nginx nginx -s reload`); renewal automation is not included yet. Do not publish DNS Control's administrative API publicly. Set `FRONTEND_URL=https://wraplink.ir`, `APP_ENV=production`, and `SECURE_COOKIES=true` in `.env`.

### Interactive domain configuration

On the first production start, `bash scripts/deploy.sh prod` prompts for a primary domain, optional additional domains and a Let's Encrypt contact email. It issues certificates using standalone HTTP-01 (port 80 must be free) and generates the Nginx configuration. For subsequent changes use `bash scripts/setup-ssl.sh` (stop Nginx first if it holds port 80), then restart Nginx. Renew with `bash scripts/renew-ssl.sh` while Nginx is running. Schedule renewal separately using cron/systemd; no timer is installed automatically. 

### Registration and transactional email

By default, production runs a **send-only Postfix + OpenDKIM** mail relay in the `mail` Compose service. The backend submits registration and password-reset email to `mail:25` over a dedicated private Docker network. The default configuration publishes no SMTP ports. Delivery to recipient MX servers requires **outbound TCP 25**, correct forward/PTR DNS, SPF, DKIM, DMARC and monitoring.

For restricted networks, configure optional build-time proxy arguments in `.env` (the verified SOCKS5 URL can be used):

```dotenv
BUILD_HTTP_PROXY=socks5h://proxy.example.com:1080
BUILD_HTTPS_PROXY=socks5h://proxy.example.com:1080
```

Then build the mail image with `docker compose -f compose.yml -f compose.prod.yml build mail`. These arguments are supplied to local service image builds and the deployment CLI and are independent of `MAIL_PROXY_ENABLED`, `MAIL_PROXY_HOST`, and `MAIL_PROXY_PORT`, which control outbound SMTP at runtime. Leave the build values blank when direct package downloads work. Build-time proxy settings do not configure Docker daemon image pulls.

See **[Self-hosted mail deployment, firewall ports and troubleshooting](docs/self-hosted-mail.md)** for the full runbook, Cloudflare records, DKIM verification, security requirements and diagnostic commands. Do not use the former Mailerever SMTP example for this deployment.

### Optional inbound mail and admin webmail

Keep `MAIL_CENTER_ENABLED=false` to retain the outbound-only configuration. Enabling Mail Center adds a public inbound listener on TCP 25 to the same Postfix service. The backend continues using the private relay. Follow the [Mail Center runbook](docs/mail-center.md) before changing MX records or opening the firewall.

### Cloudflare Turnstile CAPTCHA

Create a **Managed** Turnstile widget in the [Cloudflare dashboard](https://dash.cloudflare.com/) for `wraplink.ir` (and `www.wraplink.ir` if used). Add the two values to your private platform `.env`:

```dotenv
NEXT_PUBLIC_TURNSTILE_SITE_KEY=your_public_site_key
TURNSTILE_SECRET_KEY=your_private_secret_key
```

The site key is public and is passed through `compose.yml` as a **web Docker build argument**; changing it requires rebuilding the web image. The secret is private and reaches the Go backend through `env_file: .env`; changing it requires recreating the backend container. Never add actual secret values to `.env.example`, frontend variables, or Git.

**Enable both together:** setting only the backend secret rejects public form submissions when the frontend has no widget. The backend currently bypasses CAPTCHA validation if its secret is unset, so a missing secret is **not** secure production enforcement. Turnstile protects registration, verification resend, password-reset requests, and contact submissions.

```bash
# After editing .env:
docker compose -f compose.yml -f compose.prod.yml build web
docker compose -f compose.yml -f compose.prod.yml up -d --no-deps --force-recreate web backend
```

The backend must reach `https://challenges.cloudflare.com/turnstile/v0/siteverify` over outbound HTTPS (TCP/443); restricted networks must configure working egress before enabling enforcement. Test all four protected forms after deployment. For local development, Cloudflare provides [test keys](https://developers.cloudflare.com/turnstile/troubleshooting/testing/).

## Authoritative agent registry rollout

For the new Backend / DNS Control / Edge Agent release, apply Backend migration `000046_agent_health`, deploy compatible Edge Agents, and verify fresh `network_agent_health` heartbeats **before** enabling DNS Control snapshots. Set `WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED=true` in `.env` and recreate DNS Control only after registration is healthy. The flag defaults to `false`. **Backend Full Route eligibility already requires Backend heartbeats regardless of this flag**, so coordinate deployment on any live Full Route fleet. Follow [the rollout guide](https://github.com/Wraplink/backend/blob/master/docs/agent-registry-rollout.md).

## DNS query reporting (optional)

DNS-Control can asynchronously report DNS query metadata to Backend for the admin Network / DNS Queries view. Deploy compatible Backend and DNS-Control versions first, then set `WRAPLINK_DNS_QUERY_REPORT_ENABLED=true` in `.env` and recreate DNS-Control. The Compose stack mounts a persistent `dnsqueryspool` volume and defaults to a 64 MiB disk budget. Events not yet persisted can still be lost during abrupt shutdown; monitor reporting counters and disk usage.

See [environment variables](docs/environment-variables.md#dns-query-reporting-and-persistent-spool) and the [DNS-Control reporting runbook](https://github.com/Wraplink/dns-control/blob/main/docs/dns-query-reporting-operations.md).

### Multi-edge control API allowlist

The public HTTPS endpoints `api.wraplink.ir` and `dns-api.wraplink.ir` are restricted by source IPv4 in the generated Nginx configuration. On the **central platform host**, set `EDGE_AGENT_ALLOWED_IPS` to a comma-separated list of the **public egress IPv4 addresses** of every authorized Edge Agent (not the agent's private LAN address):

```dotenv
EDGE_AGENT_ALLOWED_IPS=185.194.190.84,185.194.191.11
```

`EDGE_AGENT_ALLOWED_IP` is supported as a legacy single-IP fallback when `EDGE_AGENT_ALLOWED_IPS` is empty. Do not set both with conflicting expectations: the plural setting takes precedence. Every generated API vhost includes explicit `allow` rules followed by `deny all`; valid agent tokens are still required. Adding an IP does **not** bypass endpoint authentication.

After deploying a changed allowlist, on the central host run:

```bash
set -a
source .env
set +a
./scripts/setup-control-api.sh --skip-certbot
```

Use `--skip-certbot` **only if** the existing `letsencrypt/live/wraplink-control-api/` certificate and private key are present. Without this flag the script performs an HTTP-01 probe and requests a certificate; set `LE_EMAIL` and ensure public port 80 reachability for that path. The script checks Nginx configuration and reloads Nginx; if validation or reload fails, investigate before retrying. Check the generated `nginx/generated/api-vhosts/control-api.conf` for all expected `allow` entries and `deny all`.

On each **edge host**, set `DNS_CONTROL_AGENT_TOKEN` to the registration credential expected by DNS Control; do not reuse `DNS_CONTROL_API_TOKEN` unless the server is explicitly configured to accept the same value. Keep tokens in private `.env` files and never commit them. Retry agent registration and confirm fresh heartbeat/registration state. A 403 from Nginx typically indicates source-IP allowlist rejection; a 401 from the upstream API indicates an authentication failure. Review both layers rather than weakening either.

### Full Route waits while an edge agent is online

For an **Automatic DNS** policy, Backend resolves the destination IPv4 and IPv6 records before allocating an agent IP in a matching family. If Backend logs `route destination DNS lookup failed` with HTTP 401, deploy the updated DNS Control image and Platform configuration. Backend's `network.dns-control-token` and DNS Control's `api.origin_ipv4_token` both read `DNS_CONTROL_API_TOKEN` from the central `.env`. Recreate DNS Control so it loads the setting. Existing agents keep using `DNS_CONTROL_AGENT_TOKEN`.

With a free, recently reported edge IP in the destination family, Backend retries allocation on its next reconciliation. Refresh **Domain resolution policies** and check that the route has an allocated IP. DNS activation follows the agent's forwarding acknowledgment.

See [environment variables](docs/environment-variables.md) for the complete settings reference.

## Multi-controller shared allocations

The optional backend-authoritative allocation mode lets independent DNS controllers consume the same active SNI and Full Route leases. Keep `WRAPLINK_SHARED_ALLOCATIONS_ENABLED=false` until coordinated staging validation is complete. See [migration and rollback](docs/shared-allocations-migration.md) and [environment variables](docs/environment-variables.md).

### Google OAuth through the platform SOCKS5 proxy

When direct Google OAuth HTTPS access is restricted, reuse the platform outbound SOCKS5 listener. Set the following in the private production `.env` file:

```dotenv
GOOGLE_OAUTH_PROXY_ENABLED=true
GOOGLE_OAUTH_PROXY_URL=socks5h://host.docker.internal:10810
GOOGLE_OAUTH_HTTP_TIMEOUT=30s
```

For a host-local SOCKS5 listener, the backend Compose service maps `host.docker.internal` to Docker's host gateway. Ensure the listener and firewall permit access from the backend network without exposing the proxy publicly. Verify connectivity before enabling the proxy; the host gateway may differ from the private network gateway. For a remote proxy, override the URL.

Replace the example hostname and port with the existing listener reachable from the backend container. Container loopback is not host loopback. Restrict listener access to trusted clients; do not expose an unauthenticated proxy publicly. Keep actual addresses and credentials out of Git. SOCKS5 resolves destination hostnames through the proxy. This setting affects only the Google OAuth HTTP client, not browser redirects, SMTP, builds, or customer connection modes. TLS verification remains enabled; proxy failures do not fall back to direct access.

Deploy a backend revision supporting these settings, then recreate the backend:

```sh
docker compose -f compose.yml -f compose.prod.yml up -d --build --force-recreate backend
```

Verify existing-user Google sign-in and new-user registration, and check backend logs for OAuth failures. To roll back, set `GOOGLE_OAUTH_PROXY_ENABLED=false`, clear the proxy URL and optional timeout, and recreate the backend. No database migration is needed for this configuration.

[Content Protection installation and rollback](docs/content-protection.md)


## Office location map (OpenStreetMap)

The Contact Us page and footer use a lazy-loaded OpenStreetMap iframe with a localized external map link. No API key or additional npm package is needed. The map uses the standard OpenStreetMap style, not a custom dark tile theme. External service availability and usage policies apply; retain attribution and review [OpenStreetMap tile usage policy](https://operations.osmfoundation.org/policies/tiles/).

```dotenv
NEXT_PUBLIC_OFFICE_MAP_LATITUDE=
NEXT_PUBLIC_OFFICE_MAP_LONGITUDE=
NEXT_PUBLIC_OFFICE_MAP_ZOOM=17
```

Set latitude and longitude to the verified office coordinates in decimal degrees (latitude -85 to 85, longitude -180 to 180). Both are required to show the embed; blank or invalid coordinates hide the iframe and leave a localized address-search link. Zoom defaults to 17 and is clamped to 3–19. These are public build-time values, not secrets. No altitude is needed.

For local development set these in `.env.local` and restart the development server. For standalone Docker builds set them in the Compose `.env` and rebuild. For central production use the platform `.env` and the platform Compose build arguments; restarting an existing image alone will not update the map.

### Verification and troubleshooting

- Verify the marker against the actual office location and check both Contact Us and footer in Persian and English, on desktop and mobile.
- If the iframe is absent, check both coordinate values and rebuild the web image. Confirm the deployed image is the newly built one.
- If the iframe is blank or blocked, test `https://www.openstreetmap.org` from the affected visitor network and inspect browser console/network errors, including any CSP frame restrictions. The external link remains available but may also be inaccessible if OSM is blocked. Server-side outbound proxy settings do not proxy visitor iframe requests.
- Check attribution, keyboard navigation, and older mobile browsers before production rollout. Live access from Iran is not guaranteed. The embed sends requests to a third party from the visitor browser.
- To disable the embed, clear both coordinates and rebuild/recreate only the web service. No database migration is needed.

### Production web-only rebuild

After the Web and Platform map implementation changes are merged and checked out, update `/opt/wraplink/platform/.env`, then run from the platform directory:

```sh
docker compose -f compose.yml -f compose.prod.yml build web
docker compose -f compose.yml -f compose.prod.yml up -d --no-deps web
```

Use the same project name and any additional Compose overlays as the existing deployment. Verify the public pages afterward. No other service restart is required.

## Session edge affinity

See [the deployment checklist](docs/edge-release.md), [the release gates](docs/edge-affinity.md) and [acceptance commands](docs/edge-acceptance.md).

## Gaming DNS staged upgrade

For an existing installation, follow [the migration 000138 runbook](docs/gaming-dns-rollout.md). Use the separate backend and Web targets during this upgrade. A full production start can also recreate Web and, with DoT configured, DNS Control.

[Crypto payment rollout and recovery](docs/crypto-payments.md)
See the [financial architecture and rollout notes](docs/financial-architecture.md) for staging checks and limitations.

See [Administrative node lifecycle](docs/node-lifecycle.md) for permissions, failover and schema 152.
