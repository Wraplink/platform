# Edge Proxy deployment

Deploy the backend and apply its Proxy migrations before starting Proxy nodes. Set `WRAPLINK_PROXY_ENABLED=true` and `WRAPLINK_NETWORK_SESSIONS_ENABLED=true` on the backend. Set `WRAPLINK_PROXY_NODE_TOKENS` to a JSON object mapping unique `proxy-` node IDs to distinct random secrets of at least 32 characters. Keep the network control key and node tokens in the deployment secret store.

Check out the verified Edge Proxy revision in `services/edge-proxy`, or set `EDGE_PROXY_SOURCE` to its path. Create a private environment file for each node and set `EDGE_PROXY_ENV_FILE` to its path in the Compose environment. Set the following values in the node's file.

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

Run `docker compose -f compose.proxy.yml config --quiet`, then build and start with `docker compose -f compose.proxy.yml up -d --build`. Use a separate Compose project and accounting volume for each node. Repeat with distinct IDs, tokens, certificates and volumes in each region.

For upgrades, keep the accounting volume attached, select a reviewed source revision and use a versioned `EDGE_PROXY_IMAGE` tag. To roll back, restore the previous tested image and configuration while keeping the accounting volume. Stop the container gracefully and reconcile pending settlements before any database rollback.

If startup fails, check the node ID and token mapping, backend HTTPS trust, policy key, TLS file permissions and accounting volume ownership. Inspect container health and logs for registration, policy freshness or settlement errors.
