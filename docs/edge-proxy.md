# Edge Proxy deployment

For staging, install the matching backend and apply its Proxy migrations before starting Proxy nodes. The current edge image requires reservation activation (migration 119), tunnel-bound rotating tickets (migration 120), and the shared block snapshot. Drain older edge images before enabling the new backend ticket protocol. Their finalized spool records can still be settled by a compatible edge instance with the same node ID and volume. Set `WRAPLINK_PROXY_ENABLED=true` and `WRAPLINK_NETWORK_SESSIONS_ENABLED=true` on the backend. Set `WRAPLINK_PROXY_NODE_TOKENS` to a JSON object mapping unique `proxy-` node IDs to distinct random secrets of at least 32 characters. Keep the network control key and node tokens in the deployment secret store.

Check out the verified Edge Proxy revision in `services/edge-proxy`, or set `EDGE_PROXY_SOURCE` to its path. Copy `config/edge-proxy.env.example` to a private environment file for each node, fill in the secrets and resolver address, and set `EDGE_PROXY_ENV_FILE` to its path in the Compose environment. Set the following values in the node's file.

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

Set `EDGE_PROXY_TLS_DIR` in the Compose environment to a directory with `fullchain.pem` and `privkey.pem`. Give the container user 10001 read access, keep the private key restricted, and recreate the container after certificate renewal. Both listeners accept TLS. Use HTTPS CONNECT clients with proxy TLS support and SOCKS5 clients that can establish TLS to the proxy or use a local TLS wrapper. Use DNS-only Cloudflare records for these TCP ports unless a Cloudflare product explicitly supports proxying the transport. Keep HTTPS backend origin verification enabled.

Publish TCP 1080 and 8443, or set `EDGE_PROXY_SOCKS_PORT` and `EDGE_PROXY_HTTPS_PORT`. Allow outbound TCP to public destinations and DNS to the configured resolver. Restrict access to private, link-local, and infrastructure networks at the firewall. The local health listener serves `/health/live` for liveness and `/health/ready` for policy freshness and recent backend registration. Startup gates listeners on backend registration and initial policy sync.

For a central API behind the [control API HTTPS setup](control-api-https.md), include the actual outbound IPv4 of every Proxy node in the existing `EDGE_AGENT_ALLOWED_IPS` list. Use the resulting backend HTTPS hostname for `EDGE_PROXY_BACKEND_URL`.

The migration sequence assumes the database has the published backend migrations before the Proxy changes. A test database that applied the earlier experimental Proxy migrations at versions 111–115 needs a fresh test database or a reviewed schema reconciliation first.

Configure `network.proxy-nodes` in the backend YAML to advertise each node on the user connection page.

```yaml
network:
  proxy-nodes:
    - id: proxy-fra-01
      host: proxy-fra-01.example.com
      socks-port: 1080
      https-port: 8443
```

## Install and verify in staging

Set `EDGE_PROXY_IMAGE` to the approved release image in the Compose environment. Use a distinct project and accounting volume for each node. A registry digest pins the image selected by the deployment.

```sh
docker compose -p wraplink-proxy-fra-01 -f compose.proxy.yml config --quiet
docker compose -p wraplink-proxy-fra-01 -f compose.proxy.yml pull edge-proxy
docker compose -p wraplink-proxy-fra-01 -f compose.proxy.yml up -d --no-build --wait
docker compose -p wraplink-proxy-fra-01 -f compose.proxy.yml ps
```

For a local build, check out a verified revision in the build context and use `up -d --build --wait` with a versioned local image tag. Compose health uses the readiness endpoint. If health fails, check node registration, DNS policy freshness, TLS file access, and spool access. Run `docker compose exec edge-proxy /edge-proxy healthcheck` with the same project and Compose file to check liveness independently.

Connect using test credentials over both TLS protocols and verify traffic against a controlled destination. Confirm live sessions, administrator disconnect, and upload and download charges. In the Proxy reservation protocol, an expired reservation that was never activated releases its hold. A finalized settlement survives restarts in the accounting volume and can be replayed idempotently. Startup also finalizes abandoned write checkpoints when their completed byte counts reached disk. A checkpoint with a pending write is evidence of an uncertain byte count. Preserve it and the corresponding hold for reconciliation.

## Upgrade and rollback

1. Record the current image digest, backend revision, Compose project name, node ID, and accounting volume. Back up the backend database before applying migrations.
2. Install a compatible backend, apply migrations, then update the edge image. Keep the node ID and accounting volume attached.
3. For edge rollback, restore the previous image and configuration, then recreate the service with `up -d --no-build --wait`. Retain the compatible backend until every newer edge has stopped.
4. Before backend schema rollback, stop dependent edges and reconcile outstanding settlements. Keep the accounting volume and database backup. Verify the previous schema and image together in staging.

## Production release gate

The opt-in SNI path for Gaming and Programmer uses the same pre-forwarding budget as Proxy. For isolated tests, apply migration 121 and set `WRAPLINK_SNI_SHARED_QUOTA=true` on an Edge Agent with HTTPS, a provisioned session agent token, and a persistent usage outbox. Full Route packet forwarding and older agents still report bytes after forwarding. Staging confirms that these paths can exceed a shared limit. Production requires a common pre-forwarding allowance across all three modes. An interrupted socket write can still leave an uncertain byte count between the kernel accepting bytes and the process persisting its result. The checkpoint preserves the confirmed count and the maximum size of the pending write. Resolve these holds before rollout. Keep DNS Control and Edge Proxy on compatible snapshot readers so managed BLOCK rules take effect in both services.
