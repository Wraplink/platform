# Edge Proxy deployment

For staging, install the matching backend and apply its Proxy migrations through 150 before starting HTTP-capable Proxy nodes. The current edge image requires reservation activation (migration 120), tunnel-bound rotating tickets (migration 121), and the shared block snapshot. Drain older edge images before enabling the new backend ticket protocol. Their finalized spool records can still be settled by a compatible edge instance with the same node ID and volume. Set `WRAPLINK_PROXY_ENABLED=true` and `WRAPLINK_NETWORK_SESSIONS_ENABLED=true` on the backend. Set `WRAPLINK_PROXY_NODE_TOKENS` to a JSON object mapping unique `proxy-` node IDs to distinct random secrets of at least 32 characters. Keep the network control key and node tokens in the deployment secret store.

From the Platform root, run `bash scripts/checkout.sh` to clone or fast-forward update all service repositories, including `services/edge-proxy`. Review and select the approved Edge Proxy revision before building, or set `EDGE_PROXY_SOURCE` to an alternative checkout path. Registry-image deployments do not require a local Edge Proxy checkout. Copy `config/edge-proxy.env.example` to a private environment file for each node, fill in the secrets and resolver address, and set `EDGE_PROXY_ENV_FILE` to its path in the Compose environment. Set the following values in the node's file.

| Variable | Value |
| --- | --- |
| `EDGE_PROXY_NODE_ID` | Unique ID beginning with `proxy-` and matching the backend token map |
| `EDGE_PROXY_REGION` | Region recorded in node and session reports |
| `EDGE_PROXY_AUTH_TOKEN` | Token for this node |
| `EDGE_PROXY_BACKEND_URL` | HTTPS backend base URL with a certificate trusted by the container |
| `EDGE_PROXY_NETWORK_CONTROL_KEY` | Backend network control key for policy synchronization |
| `EDGE_PROXY_DNS_ADDRESS` | Trusted origin resolver as a numeric IP and port, with brackets for IPv6 |
| `EDGE_PROXY_MAX_CONNECTIONS` | Combined listener connection limit, default 1000 |
| `EDGE_PROXY_DIAL_TIMEOUT` | Destination connection timeout, default 10s |
| `EDGE_PROXY_HANDSHAKE_TIMEOUT` | Client negotiation timeout, default 10s |

Set `EDGE_PROXY_TLS_DIR` in the Compose environment to a directory with `fullchain.pem` and `privkey.pem`. Give the container user 10001 read access and keep the private key restricted. Edge Proxy loads renewed certificates for new TLS handshakes without recreating the container. The SOCKS5 and HTTPS CONNECT listeners accept TLS. Use HTTPS CONNECT clients with proxy TLS support and SOCKS5 clients that can establish TLS to the proxy or use a local TLS wrapper. Use DNS-only Cloudflare records for these TCP ports unless a Cloudflare product explicitly supports proxying the transport. Keep HTTPS backend origin verification enabled.

Publish TCP 1080 and 8443, or set `EDGE_PROXY_SOCKS_PORT` and `EDGE_PROXY_HTTPS_PORT`. Allow outbound TCP to public destinations and DNS to the configured resolver. Restrict access to private, link-local, and infrastructure networks at the firewall. The local health listener serves `/health/live` for liveness and `/health/ready` for policy freshness and recent backend registration. Startup gates listeners on backend registration and initial policy sync.

For a central API behind the [control API HTTPS setup](control-api-https.md), include the actual outbound IPv4 of every Proxy node in the existing `EDGE_AGENT_ALLOWED_IPS` list. Use the resulting backend HTTPS hostname for `EDGE_PROXY_BACKEND_URL`.

The migration sequence assumes the database has the published backend migrations before the Proxy changes. A test database that applied the earlier experimental Proxy migrations at versions 111–115 needs a fresh test database or a reviewed schema reconciliation first.

Configure `network.proxy-nodes` in the backend YAML to advertise each node on the user connection page.

```yaml
network:
  proxy-nodes:
    - id: proxy-eu-01
      host: proxy-eu-01.wraplink.ir
      socks-port: 1080
      https-port: 8443
      http-port: 8080
      public-ipv4: 185.194.191.11
```

## Install and verify in staging

On the Proxy host, install Docker Engine with Compose v2 and check out Platform. For a fresh local-build installation:

```sh
git clone https://github.com/Wraplink/platform.git
cd platform
bash scripts/checkout.sh
```

For an existing Platform checkout, review local changes before running `git pull --ff-only` and `bash scripts/checkout.sh`. The checkout script updates all service repositories, not just Edge Proxy; use an explicitly approved revision for production builds. Create a private node configuration file only if it does not already exist, then fill in its token, Backend URL, control key, and resolver:

```sh
test -e .env.proxy || install -m 600 config/edge-proxy.env.example .env.proxy
```

Create or update Platform’s `.env` on this host. Compose reads these settings when it creates the service:

```dotenv
EDGE_PROXY_ENV_FILE=.env.proxy
EDGE_PROXY_TLS_DIR=/etc/wraplink/proxy-tls
EDGE_PROXY_IMAGE=registry.example.com/wraplink/edge-proxy:approved-release
EDGE_PROXY_SOCKS_PORT=1080
EDGE_PROXY_HTTPS_PORT=8443
```

Replace the example image with the approved tag or registry digest. Deploy the image and wait for readiness:

```sh
export EDGE_PROXY_PROJECT_NAME=wraplink-proxy-fra-01
bash scripts/deploy.sh proxy --image
docker compose --env-file .env -p "$EDGE_PROXY_PROJECT_NAME" -f compose.proxy.yml ps
```

For a local build, check out a verified revision at `services/edge-proxy` or set `EDGE_PROXY_SOURCE` in `.env`. Set `EDGE_PROXY_IMAGE` to a versioned local tag and run `bash scripts/deploy.sh proxy`. Keep the same Compose project name on every update of this node so that it retains its accounting volume. If multiple nodes share a host, use distinct project names, node configuration files and published ports.

If readiness fails, check backend registration, DNS policy freshness, TLS file access, and spool access. Run `docker compose --env-file .env -p "$EDGE_PROXY_PROJECT_NAME" -f compose.proxy.yml exec edge-proxy /edge-proxy healthcheck` to check liveness independently.

Connect in WrapLink from the test network over both TLS protocols and verify traffic against a controlled destination. Confirm live sessions, administrator disconnect, and upload and download charges. In the Proxy reservation protocol, an expired reservation that was never activated releases its hold. A finalized settlement survives restarts in the accounting volume and can be replayed idempotently. Startup also finalizes abandoned write checkpoints when their completed byte counts reached disk. A checkpoint with a pending write is evidence of an uncertain byte count. Preserve it and the corresponding hold for reconciliation.

## Enable the HTTP listener

The Platform deployment leaves plaintext HTTP disabled by default. After applying Backend migrations through 150, use `bash scripts/deploy.sh proxy --image --http` with the approved image, or `bash scripts/deploy.sh proxy --http` to build from the approved local source. Supply `EDGE_PROXY_HTTP_PORT` and `EDGE_PROXY_HTTP_BIND_IP` in the Compose .env. Defaults are 8080 and loopback. The overlay opts the service into both HTTP and IP authorization and waits for readiness. Configure each node’s public IPv4 and matching advertised endpoint under `network.proxy-nodes` or in Admin Network. PS5 users enter the public IPv4 and HTTP port. Secure clients continue to use the hostname for TLS certificate verification. DNS-only records for TLS endpoints and a direct, source-preserving TCP path are required.

To disable plaintext HTTP while keeping the new image, set `EDGE_PROXY_HTTP_ENABLED=false` in the Compose .env and run `bash scripts/deploy.sh proxy --image` (registry image) or `bash scripts/deploy.sh proxy` (local build) with the same project and volume. This recreates only Edge Proxy. The prior standalone installation and rollback commands are in the [Edge Proxy upgrade guide](https://github.com/Wraplink/edge-proxy/blob/main/docs/new-server-setup.md).

Merge Backend first, then Edge Proxy, Platform and Web. Roll out the Backend migration and API first. Roll out the supported Edge Proxy image through the opt-in Platform or standalone Compose files before advertising a public HTTP port. Proxy authorization is checked directly by Backend at each node, so an authorization applies immediately to eligible nodes without a distributed allowlist refresh. Active tickets renew at most every 20 seconds, with a five-second backend request timeout. Revoke a user's authorization in Admin Network, or issue a targeted disconnect from Online Network Sessions. Tunnels retain the existing durable usage spool and shared subscription ledger.

## TLS certificate renewal

Upgrade Edge Proxy to a release with TLS reload support first. Use the same Compose project, and include `--http` when that deployment has the HTTP overlay enabled. On a direct-internet Edge Proxy host, install the Certbot hook from the approved Edge Proxy checkout:

```sh
sudo bash scripts/install-proxy-certbot-hook.sh \
  /etc/letsencrypt/live/proxy-eu-01.wraplink.ir \
  /etc/wraplink/proxy-tls proxy-eu-01.wraplink.ir
sudo systemctl enable --now certbot.timer
sudo certbot renew --dry-run
```

The wrapper uses `services/edge-proxy`; set `EDGE_PROXY_SOURCE` in its process environment when the checkout is elsewhere. The installer replaces the old standard hook and validates the current lineage. Remove superseded custom restart hooks. The new hook validates and atomically publishes the TLS bundle without invoking Compose. HTTP, HTTPS CONNECT and TLS SOCKS5 stay available, and existing sessions and accounting remain in place.

For externally managed certificates, call the approved checkout's `scripts/setup-tls.sh CERT_DIRECTORY TLS_DIRECTORY TLS_HOSTNAME` after publication. The certificate manager can use the host's default CA trust bundle or provide its own with `SSL_CERT_FILE`. Monitor with `docker compose -p "$EDGE_PROXY_PROJECT_NAME" -f compose.proxy.yml exec -T edge-proxy /edge-proxy healthcheck tls`. That check warns fourteen days before expiry. A pre-reload image rollback needs a current validated PEM pair in `fullchain.pem` and `privkey.pem`.

## Upgrade and rollback

1. Record the current image digest, backend revision, Compose project name, node ID, and accounting volume. Back up the backend database before applying migrations.
2. Fence every proxy listener and drain active tunnels. Apply migrations, install a compatible backend, then update the edge image. Keep the node ID and accounting volume attached.
3. For edge rollback, restore a compatible session-only image and configuration, then recreate the service with `bash scripts/deploy.sh proxy --image` using the same project name. Retain the compatible backend until every newer edge has stopped.
4. Before backend schema rollback, stop dependent edges and reconcile outstanding settlements. Keep the accounting volume and database backup. Verify the previous schema and image together in staging.

## Full Route staging and upgrade order

The Backend branch reserves migration 112 for saved network metadata. For this release, apply the matching migrations through 150 before installing the matching agents. Versions 120 and 121 enable activation and rotating tickets. Version 122 adds the SNI ledger binding, 123 adds the Full Route allocation binding, 124 allows unlimited Full Route to settle actual counters, and 125 records operator reconciliation evidence. Databases that applied the earlier draft numbering need a fresh staging database or a reviewed schema reconciliation.

1. Drain legacy listeners and existing route connections. Keep all previously owned route IPs in the node's protected inventory until their conntrack state has drained. Preserve accounting volumes. Flush all legacy usage outboxes and verify that Backend accepted their final reports before enabling strict quota.
2. Upgrade Backend and DNS Control. Start strict Edge Agents with shared allocations, a session agent token, HTTPS, the persistent usage outbox, and `WRAPLINK_ROUTE_SHARED_QUOTA=true`. Disable legacy Full Route reporting and local OUTPUT DNAT. Enable `WRAPLINK_SNI_SHARED_QUOTA=true` on any node advertising SNI.
3. After the drain, set `WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA=true` on Backend and DNS Control. The control planes deny new allocation or grant requests from agents without the quota capability. Backend also rejects legacy post-forwarding usage reports while strict quota is enabled. Preserve any outbox rejected after cutover and reconcile it separately before closing the migration. Admission checks cannot revoke forwarding already cached by an old process. Keep legacy ingress fenced during the upgrade and rollback.
4. Verify actual admitted TCP and UDP traffic. Route budgets count L3 packets and both directions, including headers and retransmissions. SNI and Proxy count stream bytes. Unlimited Full Route bypasses the kernel byte cap and keeps its expiry and directional accounting.

## Reconciling an interrupted allowance

Keep the journal and any surviving counters. After fencing the affected sender and confirming the allowance has expired, a network-management administrator can submit a verified result to `POST /api/v1/admin/network/usage/reconcile`. Supply `id`, `upload_bytes`, `download_bytes`, and `evidence` describing the independent measurement. Identical retries are idempotent and conflicting retries are rejected. A pending socket write or missing kernel counter does not establish a zero count. For interrupted Proxy or SNI writes and lost Full Route counters, the owning edge checks Backend for the audited settlement receipt before removing the stale journal. The SNI journal records the allowance before activation and persists confirmed counts before retrying settlement. If the journal proves that a write never started, the agent can settle zero after expiry. Upgrade Backend before agents so that the receipt endpoints are available.

## Isolated release qualification

The [shared quota lab](../scripts/shared-quota-lab/) runs live Backend and PostgreSQL, two Edge Proxy processes, and separate SNI and Full Route forwarding nodes. It drives all five paths against one limited subscription. The origins measure SNI and Proxy bytes and a separate, later netfilter hook measures admitted Full Route L3 bytes. The lab checks legacy outbox drain and ingress fencing before switching Backend to strict mode. It then verifies SNI and Full Route recovery after process kills, preserves an activated hold after injected counter loss, and verifies that the unselected Proxy node denies the same source address.

Use a disposable Linux host with Docker networking and the required network namespace capabilities. Keep sibling checkouts of Backend, DNS Control, Edge Agent, Edge Proxy and Platform. Provision a dedicated local PostgreSQL database named `wraplink_combined_lab` in a test container and apply all migrations from the Backend checkout. The runner takes its loopback DSN from `WRAPLINK_LAB_DATABASE_URL` and the container name from `WRAPLINK_LAB_DB_CONTAINER`. It leaves the lab database and captures available for inspection, including the deliberate unresolved hold.

```bash
export WRAPLINK_LAB_BIN_DIR="$(mktemp -d)"
export WRAPLINK_LAB_ROLLBACK_REF=6a95274482c058e8abff39cc992270c5037f9102
bash scripts/shared-quota-lab/build.sh
docker build -t wraplink-quota-lab:local scripts/shared-quota-lab
docker network create --internal --subnet=11.77.42.0/28 wraplink-combined-lab
python3 scripts/shared-quota-lab/run.py
docker network rm wraplink-combined-lab
```

To exercise the Compose deployment, set `WRAPLINK_LAB_COMPOSE_CURRENT_IMAGE` and `WRAPLINK_LAB_COMPOSE_ROLLBACK_IMAGE` to two locally available Edge Proxy images. The legacy image is a build input only. The runner verifies node isolation without reopening a credential-capable listener.

The lab's fixed address range is confined to the internal Docker network. Keep the production ingress fence and drain verification as deployment steps for the actual legacy fleet.

## Production release gate

The opt-in Full Route agent closes admission before persisting its final counters. Process restarts can recover surviving counters by reservation ID. A kernel restart can destroy counters, and a process crash can interrupt a socket write before the final count reaches disk. Keep those holds and the local journals for reconciliation. The deploy flags remain disabled by default.

When rolling back, fence legacy ingress first. Keep a compatible Backend and the accounting volumes until every open reservation has been settled or reconciled. A schema rollback can refuse to run while newer accounting rows would violate the old constraints. Never delete those rows to force a downgrade.

## Central upgrade and schema rollback commands

Run these from the existing central Platform checkout after approval. Keep the existing Compose project and append any overlays already used by the deployment. Supply the approved Backend and Web tags or full commits in `BACKEND_RELEASE` and `WEB_RELEASE`.

```sh
umask 077
central=(docker compose -f compose.yml -f compose.prod.yml)
git -C services/backend rev-parse HEAD > .backend.before-proxy-http
git -C services/web rev-parse HEAD > .web.before-proxy-http
"${central[@]}" exec -T postgres sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > proxy-http-before.dump
test -s proxy-http-before.dump
git -C services/backend fetch origin
git -C services/backend switch --detach "${BACKEND_RELEASE:?Set the approved Backend release}"
"${central[@]}" run --rm --no-deps migrate
"${central[@]}" exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT version,dirty FROM schema_migrations"'
"${central[@]}" up -d --no-deps --build backend
```

Confirm the migration reports version 129 or later with `dirty = false`. Check Backend readiness and enable the approved Edge Proxy release using the standalone guide or the Platform overlay above. Then update Web.

```sh
git -C services/web fetch origin
git -C services/web switch --detach "${WEB_RELEASE:?Set the approved Web release}"
"${central[@]}" up -d --no-deps --build web
```

For central rollback, first disable all proxy ingress on every Proxy node, restore compatible edge binaries, and verify pending spools and reconciliation with the new Backend. Keeping the additive schema and Backend in place is sufficient for an edge-only rollback. Keep the schema in place for an application rollback unless the target Backend requires a downgrade. The example below is only for a database at clean version 129 whose target Backend supports version 128. Export the CIDR list first. Migration 129’s down migration deletes the restrictions table. Review the exact starting and target versions before any other schema rollback.

```sh
set +x
central=(docker compose -f compose.yml -f compose.prod.yml)
git -C services/web switch --detach "$(cat .web.before-proxy-http)"
"${central[@]}" up -d --no-deps --build web
"${central[@]}" stop backend
proxy_db_url=$("${central[@]}" exec -T postgres sh -c 'printf "%s" "postgres://$POSTGRES_USER:$POSTGRES_PASSWORD@postgres:5432/$POSTGRES_DB?sslmode=disable"')
"${central[@]}" run --rm --no-deps migrate -path /migrations -database "$proxy_db_url" down 1
unset proxy_db_url
git -C services/backend switch --detach "$(cat .backend.before-proxy-http)"
"${central[@]}" up -d --no-deps --build backend
```

## Standard SOCKS5 TCP

After applying Backend migrations through 150 and upgrading to a compatible Edge Proxy, set
`EDGE_PROXY_SOCKS5_ENABLED=true` in the Compose .env and run the existing
`bash scripts/deploy.sh proxy` command, or add `--image` for a registry image.
The default publish port is TCP 1081. Set `EDGE_PROXY_SOCKS5_BIND_IP`
to the intended ingress IP after testing on loopback. Keep the existing project
name and accounting volume. To disable the listener, set
`EDGE_PROXY_SOCKS5_ENABLED=false` explicitly. The same persistence applies to
`EDGE_PROXY_HTTP_ENABLED`; `--http` still opts in for that deployment.

Use remote DNS in standard SOCKS5 clients so the proxy receives the destination
domain. Only open TCP for this listener. The
[Edge Proxy protocol guide](https://github.com/Wraplink/edge-proxy/blob/main/docs/standard-proxy-compatibility.md)
covers authentication, rollback and the physical PS5 acceptance checklist.

## Enable SOCKS5 UDP after applying migrations through 129

Set these variables in the Compose .env using the actual client-reachable
address and host bind address. Persist the settings across upgrades.

```dotenv
EDGE_PROXY_SOCKS5_ENABLED=true
EDGE_PROXY_SOCKS5_UDP_ENABLED=true
EDGE_PROXY_SOCKS5_UDP_ADVERTISE=198.51.100.10
EDGE_PROXY_SOCKS5_BIND_IP=198.51.100.10
EDGE_PROXY_SOCKS5_UDP_PORTS=41000-41063
```

On an approved edge deployment, run `bash scripts/deploy.sh proxy` or
`bash scripts/deploy.sh proxy --image` for the registry release. Keep the
same project, certificate directory and accounting volume. Forward only the
configured UDP range and preserve inbound source IP and port. The node badge
reflects reported readiness. Verify external reachability separately. To roll
back, set `EDGE_PROXY_SOCKS5_UDP_ENABLED=false`, fence the UDP range, and
withdraw the UDP-capable image before rolling back its Backend schema. Keeping migrations applied is preferred for an Edge-only rollback.

### Repeat the TCP comparison

Run WrapLink and the V2Ray baseline on the same host with the same firewall and
client and origin paths. Use matching HTTP or SOCKS5 configurations on an
isolated network. Authorize the benchmark source in WrapLink and serve a fixed
HTTPS object from a separate origin. The script alternates ordering across two
rounds, checks the response size each time, and reports aggregate goodput,
median TCP connect time, and p95 first-byte and completion times.

```sh
python3 scripts/compare-proxy-tcp.py \
  --wraplink http://127.0.0.1:8080 --v2ray http://127.0.0.1:18080 \
  --interface CLIENT_IP --url https://isolated.example:9443/ \
  --bytes 1048576 --requests 16 --concurrency 4
```

In the isolated HTTP CONNECT smoke run with V2Ray 5.53.0, each round retrieved
16 MiB per proxy. WrapLink measured 194.0 and 246.8 Mbps; V2Ray measured 756.3
and 708.3 Mbps. WrapLink p95 completion time was 168.4 and 127.2 ms versus
42.2 and 42.7 ms. The V2Ray baseline used direct forwarding; its path had no
WrapLink authorization, accounting, or journal writes. These are fixture
results. Production capacity and UDP performance require separate measurement.

### Independently measured accounting

In the two-node PostgreSQL lab, the origin counted 262,144 TCP payload bytes
and 72,000 UDP payload bytes across simultaneous SOCKS5 flows. Backend settled
334,144 bytes on the shared subscription. A separate quota test admitted
exactly 1,800 measured UDP bytes, settled 1,800 bytes, and then stopped.
Killing an active node after its completed UDP checkpoint recovered another
1,800 measured bytes on restart. The active UDP association closed on both
remote disconnect and subscription expiration. Traffic sent only to a SOCKS
relay and UDP framing are excluded from these counters.


### Proxy security policy

Apply Backend migrations through 150. Manage Proxy destination CIDRs under **Admin → Domain resolution policies → Proxy destination restrictions**. These restrictions take precedence over numeric gaming allowlists. A shared IP can serve multiple domains. Use a CIDR restriction when the entire address must be inaccessible. Edge Proxy never uses reverse DNS as domain identity.

All listeners require an active IP session on this node. UDP is disabled by default. When enabled, clients must declare a stable public UDP source port and send datagrams from the TCP peer IP and that port. Clients that send wildcard source ports cannot use this mode. Standard SOCKS5 UDP carries no packet authentication.

Deployment rejects configured HTTP, SOCKS5 and UDP enablement values other than `true` and `false`. An omitted value inherits the existing container setting. Once a healthy policy refresh completes, active destinations are rechecked within one second. If all policy refreshes fail, the last snapshot expires after five minutes and affected connections close within a further second.

See the [CONNECT diagnostics and Canadian rollout guide](proxy-connect.md) for reproduction, verification and rollback.

## Session-only cutover

The base Compose service sets `EDGE_PROXY_IP_AUTH_ENABLED=true` for all listeners. Direct binary startup defaults to true and rejects false. Remove `EDGE_PROXY_DEV_USERNAME`, `EDGE_PROXY_DEV_PASSWORD`, `EDGE_PROXY_HTTP_CREDENTIALS_ENABLED` and `EDGE_PROXY_SOCKS5_CREDENTIALS_ENABLED` from both host and node environment files. Keep `EDGE_PROXY_AUTH_TOKEN`, `EDGE_PROXY_NETWORK_CONTROL_KEY` and certificate settings. Plain listener overlays only enable their transports.

Start with clean schema 149. A previous development build of 150 may lack the protocol binding. Check for both `proxy_credentials.proxy_protocol` and the validated `proxy_active_session_only` constraint with a protocol restriction before opening traffic. Stop if either is missing. Do not force the migration version. Verify a backup restore on the target PostgreSQL image and compare settled usage and order totals before cutover. Keep the same Compose project name to reuse the accounting volume.

1. Back up PostgreSQL and record image digests. Block ingress on every proxy port and drain active tunnels. Preserve node IDs, distinct node tokens, control keys, certificates and spool volumes.
2. Apply migration 150, then upgrade every Backend. This retires all old grants and requires fresh registrations. Do not route traffic to an old backend. Updated nodes and backends reject the old registration and authentication formats.
3. Upgrade all proxies and this Compose configuration. Remove old password flags and development logins from host environments. Preserve source IP through firewalls and load balancers. Check TLS, registration, command polling and settlement replay.
4. Upgrade Web. Select a node and press Connect before importing the new V2Ray JSON or QR. Configure PS5 with HTTP host and port only. For SOCKS5 select no authentication and remote DNS. A change of public IP, address family, node or protocol requires reconnecting. Disconnect before changing listeners. Only the selected listener accepts the grant.
5. Test disconnected denial, active traffic, wrong node, old credentials, revocation and settled usage before admitting traffic. On failure close ingress and restore a compatible session-only stack. If reverting the schema, stop all services first and keep proxy traffic blocked until session enforcement is restored.

The first active account to acquire the public address owns all traffic from that address on the selected node. A competing claim receives CLIENT_IP_IN_USE. Every device behind that NAT can use the grant and consume the owner's quota. Avoid shared networks where this is unacceptable. The backend cannot identify individual people behind CGNAT.

New traffic requires online authorization. Edge acknowledgment confirms the binding was received, not client reachability. Renewal checks run within 20 seconds with a five-second request timeout and a hard 60-second lease cap. Disconnect, plan suspension or exhaustion prevent renewal. Existing sockets cannot migrate between nodes.

### Isolated core regression

Run `TEST_CURL=1 bash platform/scripts/proxy-lifecycle/run.sh` for verified TLS to a local HTTPS origin with simulated IPv4 and IPv6 peers. Each HTTP, HTTPS and SOCKS5 proxy must deny before Connect and after Disconnect. During Connect only the selected listener may pass. The Edge sends its listener identifier with each internal authorization. Update Backend and Edge together behind closed ingress.

With sibling web, backend, platform and edge-proxy checkouts, run
`TEST_PROXY_CORES=1 bash platform/scripts/proxy-lifecycle/run.sh` from their parent.
Use Go 1.26, Docker, Python 3, OpenSSL, Node 24, xray and v2ray on PATH.
The lab uses a disposable PostgreSQL
database, a simulated peer IP and a TCP echo origin. It changes the local inbound
port and adds a temporary trust anchor for TLS. It checks manual and generated
JSON separately and reconciles session usage. Run without the flag for the concurrency,
renewal and disconnect suite.

Run `TEST_DASHBOARD=1 bash platform/scripts/proxy-lifecycle/run.sh` with Web
dependencies and Playwright Chromium installed for the login and Connect test.
The browser uses real authentication and entitlement handlers alongside fixture
data for unrelated dashboard services. The lab substitutes peer addresses on
loopback and checks HTTP CONNECT and SOCKS5 echo traffic, credential rejection,
disconnect timing and settled bytes. Verify public routing separately.

The dashboard defaults to V2Ray JSON with a servers array. For Xray 26.12.22
and clients requiring flat outbound settings, enable the Xray toggle before
copying the configuration or opening the QR guide. Both formats omit proxy
credentials. The core lab was tested with V2Fly 5.53.0 and Xray 26.12.22.
