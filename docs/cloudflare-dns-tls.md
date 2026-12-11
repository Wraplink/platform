# Cloudflare DNS and central Platform TLS

This guide covers the central Nginx deployment, not Edge Proxy or Edge Agent certificates. Examples use wraplink.ir and central IPv4 45.149.76.193; substitute your actual addresses.

## 1. Cloudflare DNS

Add the zone to Cloudflare and configure the registrar's assigned nameservers. Preserve existing MX, TXT, DKIM, SPF and DMARC records.

| Type | Name | Target | Proxy status |
| --- | --- | --- | --- |
| A | @ | 45.149.76.193 | DNS only |
| CNAME | www | wraplink.ir | DNS only |
| A | api | 45.149.76.193 | DNS only |
| A | dns-api | 45.149.76.193 | DNS only |

Use Auto TTL. Add AAAA only if the corresponding service is reachable over IPv6. Remove stale conflicting records. Keep control APIs DNS-only: the Nginx source-IP allowlist depends on direct client addresses. DNS, DoT, mail and native Proxy listeners must not be put behind ordinary Cloudflare HTTP proxying. If a separate DoT host uses a different IP, use a dedicated DNS hostname and certificate for that host.

In SSL/TLS settings choose Full (strict) for any subsequently proxied website. Never use Flexible. DNS-only traffic terminates TLS directly at Nginx. Do not enable orange-cloud website proxying until real-client-IP handling, application security and rate limits have been reviewed.

Verify from an external network:

```bash
dig +short A wraplink.ir
dig +short A www.wraplink.ir
dig +short A api.wraplink.ir
dig +short A dns-api.wraplink.ir
```

## 2. Obtain and configure certificates (existing supported HTTP-01 workflow)

On the central Platform host, from the checkout, configure the private .env with APP_ENV=production, FRONTEND_URL=https://wraplink.ir and SECURE_COOKIES=true. Keep existing secrets and overlays.

For a new installation with TCP/80 free, run:

```bash
bash scripts/setup-ssl.sh
```

Enter wraplink.ir as primary domain, www.wraplink.ir as additional domain and your real ACME contact email. The script generates nginx/generated/default.conf and stores certificates under letsencrypt/live/wraplink.ir. Then run bash scripts/deploy.sh prod. For an existing installation, do not stop Nginx or reissue a valid certificate unnecessarily; inspect existing certificate SANs first. The setup script reuses existing certificate files and does not expand SANs automatically.

Allow inbound TCP/80 and 443 for website HTTP-01 and HTTPS. Keep application ports private. For separate API certificates and source allowlists follow [Control API HTTPS](control-api-https.md). Use actual egress addresses of authorized agents/controllers, not arbitrary example IPs. Preserve existing allowlists.

## 3. Optional Cloudflare DNS-01 issuance

DNS-01 avoids needing port 80 for certificate validation. Create a Cloudflare API token scoped only to the wraplink.ir zone with Zone DNS Edit and Zone Read. Do not use the global API key. Keep credentials outside Git and .env, readable only by the issuing operator/root.

```bash
sudo install -d -m 700 /etc/wraplink/acme
sudoedit /etc/wraplink/acme/cloudflare.ini
sudo chmod 600 /etc/wraplink/acme/cloudflare.ini
```

File content: `dns_cloudflare_api_token = YOUR_TOKEN`. Never paste the real token into logs or shell arguments.

From the Platform checkout, for a NEW website certificate lineage:

```bash
mkdir -p letsencrypt
docker run --rm \
  -v "$PWD/letsencrypt:/etc/letsencrypt" \
  -v /etc/wraplink/acme/cloudflare.ini:/run/secrets/cloudflare.ini:ro \
  certbot/dns-cloudflare:v3.3.0 certonly \
  --dns-cloudflare --dns-cloudflare-credentials /run/secrets/cloudflare.ini \
  --dns-cloudflare-propagation-seconds 60 \
  --cert-name wraplink.ir -d wraplink.ir -d www.wraplink.ir \
  --agree-tos --non-interactive --email YOUR_REAL_EMAIL
```

Use a reviewed available image version. The certificate is publicly trusted Let's Encrypt, not a Cloudflare Origin CA certificate. Run setup-ssl.sh with matching names to generate the website Nginx config using the existing files. Its HTTP-01 prompt is still present even when reusing a DNS-01 certificate. Do not use this command blindly to migrate existing lineages; inspect Certbot certificates and renewal configuration first, back up letsencrypt and generated Nginx config, and plan migration separately. The existing control API setup script still uses HTTP-01; keep its separate certificates and allowlists.

## 4. Renewal

For HTTP-01-only installations use scripts/renew-ssl.sh after confirming all lineages support webroot validation. For DNS-01 or mixed installations do NOT use that script unchanged: it forces webroot. Use the DNS plugin image with the same credential mount and let Certbot use each lineage's saved authenticator. Existing standalone HTTP-01 lineages must first be migrated to working webroot validation or handled separately.

```bash
docker run --rm \
  -v "$PWD/letsencrypt:/etc/letsencrypt" \
  -v "$PWD/www/certbot:/var/www/certbot" \
  -v /etc/wraplink/acme/cloudflare.ini:/run/secrets/cloudflare.ini:ro \
  certbot/dns-cloudflare:v3.3.0 renew --dry-run
```

After a successful dry run, repeat without --dry-run and reload Nginx:

```bash
docker compose -f compose.yml -f compose.prod.yml exec -T nginx nginx -t
docker compose -f compose.yml -f compose.prod.yml exec -T nginx nginx -s reload
```

Retain the existing Compose project and overlays. Schedule the tested renewal command and successful-renewal reload with a systemd timer or cron; monitor failures and expiry. This guide does not install a timer or change deployment scripts.

## 5. Verify

```bash
for host in wraplink.ir www.wraplink.ir api.wraplink.ir dns-api.wraplink.ir; do
  openssl s_client -connect "$host:443" -servername "$host" \
    -verify_hostname "$host" -verify_return_error -brief </dev/null
done
```

Test the website from an external client and API access from authorized and unauthorized networks. A valid TLS handshake alone does not prove authorization. For client DoT use the separate README DNS over TLS instructions. Back up certificates securely; never commit private keys or Cloudflare credentials.
