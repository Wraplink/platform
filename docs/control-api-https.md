# Control API HTTPS setup (central production host)

The website certificate covers only `wraplink.ir` and `www.wraplink.ir`. The edge agent needs HTTPS endpoints at `api.wraplink.ir` and `dns-api.wraplink.ir`.

1. Point both API hostnames to the central public IPv4 (DNS-only if using Cloudflare). Ensure public TCP/80 reaches the production Nginx container.
2. Deploy the updated platform files: `bash scripts/deploy.sh prod`. This mounts `nginx/generated/api-vhosts` read-only into Nginx.
3. On the **edge host**, check its real outbound public IPv4 (NAT may differ from its inbound address), then set `EDGE_AGENT_ALLOWED_IP` to that observed source IP on the central host.
4. Run `LE_EMAIL=you@example.com EDGE_AGENT_ALLOWED_IP=185.194.190.84 bash scripts/setup-control-api.sh` on the central host. Replace both values with the actual email and observed source IPv4.
5. The script probes the **local Nginx listener** using `--noproxy '*'` and `--resolve` before contacting Let's Encrypt. Separately verify the public HTTP-01 URL from the Edge Agent or another external network: a central host's outbound proxy or hairpin NAT can return an unrelated HTML page for its own public hostname. If it fails, investigate DNS, external proxies, Nginx, or the challenge volume rather than repeatedly invoking Certbot.
6. Once the probe passes, Certbot issues a **separate** certificate for the two API hostnames, writes dedicated Nginx vhosts, checks syntax and reloads Nginx without stopping the website.
7. Configure the edge agent's Backend and DNS Control URLs to these HTTPS hostnames. Keep their existing API tokens/keys; IP allowlisting is additional protection, not a replacement for authentication.

The script currently proxies all paths on each API hostname, subject to IP allowlisting and upstream authentication. Before opening access more broadly, audit the exact agent-required endpoints and restrict location paths. Do not place a Cloudflare-proxied hostname in front of this source-IP allowlist without a trusted-real-IP design.

## Troubleshooting

- **404 on HTTP-01**: Verify `docker exec wraplink-nginx-1 cat /var/www/certbot/.well-known/acme-challenge/<test-file>` and then request `http://api.wraplink.ir/.well-known/acme-challenge/<test-file>`. Both must show the same content.
- **403 from API**: The agent's observed egress IPv4 may differ from its assigned public IPv4.
- **401 from API**: The application rejected the supplied credentials.
- **Nginx config not visible**: Recreate the Nginx container with the updated Compose mounts; `nginx -s reload` alone cannot add a missing Docker bind mount.
- **Certificate renewals**: Certbot webroot renewal must be scheduled separately and Nginx reloaded after successful renewal; this setup script performs initial issuance/configuration only.

## Shared allocation API access

In shared mode, every DNS controller and edge agent must reach the backend HTTPS API. Include their actual outbound addresses in the central API allowlist. DNS snapshot requests use `X-Network-Control-Key`; edge allocation requests use the individual agent bearer token and `X-Network-Agent-ID`. Existing DNS registration and backend health authentication remain necessary. See [migration](shared-allocations-migration.md).


## Cloudflare DNS-01 for edge origin resolvers

This is separate from the central Nginx control API certificates above and from the client-facing DNS-over-TLS certificate. The Edge Agent terminates HTTPS natively on TCP/9092; no additional Nginx or Cloudflare proxy is needed.

For each edge resolver:

- Create a DNS-only A record in Cloudflare (for example `edge-eu-02-resolver.wraplink.ir`); add AAAA only for reachable IPv6.
- Create a zone-scoped Cloudflare API token with Zone / DNS / Edit and Zone / Zone / Read. Keep it on the certificate-issuing edge host, in a root-only credentials file.
- Install `certbot` and `python3-certbot-dns-cloudflare`, issue a publicly trusted Let's Encrypt certificate using DNS-01, and configure the native TLS listener, read-only PEM mount and renewal hook as described in the [Edge Agent setup guide](https://github.com/Wraplink/edge-agent/blob/main/docs/new-agent-setup.md#cloudflare-dns-01-certificate-setup-debian-13).
- Restrict TCP/9092 at the edge firewall and in `origin_dns.allowed_ips` to the actual outbound IPs of all authorized DNS Control hosts. DNS-only records preserve direct connections; do not enable Cloudflare proxying for this endpoint.

### Configure the central platform

On the platform host, edit the private `.env`:

```dotenv
DNS_ORIGIN_AGENT_URL=https://edge-eu-02-resolver.wraplink.ir:9092
DNS_GAMING_EDGE_URLS=https://edge-eu-02-resolver.wraplink.ir:9092
DNS_ORIGIN_AGENT_TOKEN=<shared-secret-at-least-32-characters>
```

After deploying DNS Control with multi-origin pool support, both variables accept comma-separated trusted HTTPS base URLs, each using the same origin bearer token. Both support round-robin selection, failover and endpoint cooldown; Developer retains managed DNS policies, while Gaming rewrites eligible domains. Older DNS Control versions accept only one general origin URL. DNS Control appends `/api/v1/dns/resolve`. The resolver pool is separate from the registered SNI address pool. Explicitly set the general URL to HTTPS (or empty to disable general delegation); the Compose default otherwise retains a legacy HTTP URL. Do not copy Cloudflare credentials or edge private keys to the platform.

For production with DNS over TLS enabled:

```bash
docker compose --env-file .env -f compose.yml -f compose.prod.yml \
  -f compose.dns.yml -f compose.dot.yml config --quiet
docker compose --env-file .env -f compose.yml -f compose.prod.yml \
  -f compose.dns.yml -f compose.dot.yml up -d --no-deps --force-recreate dns-control
```

Omit `compose.dot.yml` only if the existing deployment does not use DoT. Retain any other overlays used by your deployment. Verify only nonsecret configuration:

```bash
docker inspect wraplink-dns-control-1 --format '{{range .Config.Env}}{{println .}}{{end}}' \
  | grep -E '^(DNS_ORIGIN_AGENT_URL|DNS_GAMING_EDGE_URLS)='
openssl s_client -connect edge-eu-02-resolver.wraplink.ir:9092 \
  -servername edge-eu-02-resolver.wraplink.ir \
  -verify_hostname edge-eu-02-resolver.wraplink.ir \
  -verify_return_error -brief </dev/null
curl -4 -sS --noproxy '*' --connect-timeout 5 --max-time 10 \
  -o /dev/null -w 'HTTP status: %{http_code}\n' \
  -X POST https://edge-eu-02-resolver.wraplink.ir:9092/api/v1/dns/resolve
```

Expect valid TLS and HTTP 401 without a token; 403 suggests a source allowlist problem. Verify actual authenticated resolution with Gaming A/AAAA queries from an entitled client and check DNS Control logs for origin errors. On each edge, monitor Certbot renewal and certificate expiry; the edge renewal hook updates the mounted PEM files without a platform restart. Never expose tokens through unfiltered Compose output.

The central control API HTTP-01 setup remains unchanged. This procedure does not convert central Nginx or client DoT certificates to DNS-01.
