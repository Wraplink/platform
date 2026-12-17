# Optional Mail Center

The base Compose file still runs one outbound Postfix relay. Backend verification, reset and notification delivery continues on private mail:25, using the existing SMTP_FROM, OpenDKIM keys, queue and optional SOCKS5 transport. There is no dependency on administrator credentials for those calls. The optional overlay builds an additional stage of that same service image. It publishes TCP 25 to a dedicated smtpd listener on 2525. That listener has no trusted-network relay exception. Rspamd checks inbound mail over the private scan network. Postfix looks up recipients and aliases in PostgreSQL and delivers by LMTP over a shared socket to Dovecot. Maildir homes use immutable mailbox UUIDs. IMAPS 993 and STARTTLS submission 587 are private. Only the Go service handles mailbox credentials. The Web app uses the authenticated HTTP API.

## Prepare before enabling

1. Back up PostgreSQL, mailqueue, mailkeys, configuration and secrets. Confirm existing production delivery and record a controlled verification, password reset and notification event. Deploy the compatible Backend with migration 133 and the feature off. Keep the previous relay image available.
2. Configure the existing MAIL_DOMAIN and MAIL_HOSTNAME. Set MAIL_DOMAINS to lowercase comma-separated hosted names without spaces. Only include domains for which this host should accept **all** mail. Do not divert a live domain from a provider until every recipient and alias is provisioned. Off-domain outbound mail bypasses virtual lookups. Mail to hosted domains depends on the directory and Dovecot.
3. Generate MAIL_DB_PASSWORD and MAIL_CENTER_KEY independently with openssl rand -hex 32. Store them outside Git. The former is for the restricted mail_lookup login. The latter encrypts account secrets and must be backed up separately. Set MAIL_CERT_DIR to a dedicated absolute directory with fullchain.pem and privkey.pem for MAIL_HOSTNAME, including intermediate certificates. Use files accessible inside the mount, not symlinks to an unmounted archive. Reload both services after renewal. MAIL_ATTACHMENT_BYTES defaults to 6291456 and may be lowered.
4. With the migrated PostgreSQL service running, run bash scripts/mail-lookup.sh. Use only on a dedicated cluster with a reserved mail_lookup role. The script grants SELECT on two views. Re-run after lookup password rotation and recreate mail and dovecot with the updated environment.
5. In a maintenance window after approval, set MAIL_CENTER_ENABLED=true. The existing dev and prod deployment script adds compose.mail.yml. For manual Compose commands use the same project name and include the base, environment and mail files together. Check effective configuration privately with docker compose config -q using those files. Never print resolved secrets in CI logs.
6. Keep inbound TCP 25 firewalled during provisioning. In Admin permissions grant Mail Center and, separately, Manage mail accounts or Retire mail accounts. In Mail Center → Accounts enable the domain and add each address, quota in MiB or GiB, display name and signature. Search for active administrators by name or email. Each assignment grants read access. Check Send only where needed. The transactional sender is reserved. Configure aliases and optional copy forwarding to another enabled local address. Chains and external redirection are excluded. Verify both grant and revocation before opening traffic. Retiring an account preserves its data. Do not reuse its UUID.
7. Confirm STARTTLS, recipient rejection, storage, private submission, alias delivery, notification event tracking and off-domain delivery with controlled recipients. Only then cut over MX. A local SMTP 250 confirms acceptance at that hop only.

## DNS and network example

For each domain, substitute your actual host and public addresses. Set the public address PTR at the provider to the mail hostname and verify forward resolution. Publish the existing selector from /etc/opendkim/keys/mail.txt in the mail container for every signing domain. Preserve prior senders in a single SPF record. Start DMARC in monitoring mode and review authentication results before enforcing a stricter policy.

    mail.example.test. IN A 192.0.2.10
    example.test. IN MX 10 mail.example.test.
    example.test. IN TXT "v=spf1 mx -all"
    mail._domainkey.example.test. IN TXT "v=DKIM1; k=rsa; p=REPLACE_WITH_PUBLIC_KEY"
    _dmarc.example.test. IN TXT "v=DMARC1; p=none"

Do not publish an AAAA record for this IPv4-only relay. Allow inbound and outbound TCP 25 and resolver access. Check hosting restrictions on port 25 and DNS blocklist queries. A SOCKS5 route for outbound mail does not forward inbound connections. Keep 587, 993, PostgreSQL, the Rspamd controller and LMTP private. Rspamd handles SPF, DKIM, DMARC and spam according to its rules and DNS availability. Validate scores and actions with your resolver. Set MAIL_AV_ENABLED=true to add the private ClamAV scanner via compose.mail-av.yml. Allow memory for signature loading and outbound access for definition updates. Confirm signature freshness and inspect Rspamd CLAM_VIRUS results. Treat scanner downtime as degraded protection. Default installations do not run ClamAV. Treat every attachment as unsafe.

## Monitoring and recovery

Use Compose ps, docker compose logs --since 10m mail dovecot rspamd, postqueue -p in mail and doveadm quota get -u ADDRESS in dovecot. Monitor deferred queue age, rejection rates, disk capacity, certificate expiry and IMAP health. Limit log access because SMTP metadata includes addresses. Never log credentials, message text or attachments. For a temporary recipient failure verify mail_lookup access, active domain, quota and LMTP socket. For submission failures check TLS chain and sender ownership. For accepted_without_copy check quota and Sent permissions before any resend. Use the Backend mail_sends and mail_audit tables for structured status and accountability.

Back up the database with pg_dump -Fc and the maildata, mailkeys and mailqueue volumes using encrypted snapshots with ownership preserved. Quiesce writers and stop mail and dovecot for consistent volume snapshots. Keep encrypted backups separate from MAIL_CENTER_KEY. Test restoration on an isolated host with outbound traffic blocked. Restore the matching database, key material and volumes under the same Compose project, restore numeric ownership (Maildir UID/GID 5000), reapply lookup grants and verify doveadm mailbox list and IMAP counts. Reconcile queued message IDs before enabling delivery to avoid duplicate sends. Never run down -v on a live project.

To roll back, first restore previous MX routing or arrange upstream queuing, stop new mailbox writes, drain or preserve the queue, then disable MAIL_CENTER_ENABLED and recreate the original mail and backend services without the overlay. Stop the optional services and retain volumes. Keep migration 133 until retention and recovery have been approved. Its down migration removes mailbox metadata. Recheck the original auth and notification flows after rollback.

## Repeatable tests

Run bash scripts/test-mail-relay.sh IMAGE against the default relay build. Run bash scripts/test-mail-stack.sh ../backend with the compatible backend checkout, recent Docker Compose supporting !override, OpenSSL and a free 10.244.199.0/24 subnet. The script builds an isolated project with generated credentials, no published ports and disposable volumes. It applies migrations, checks TLS, relay denial, unknown recipients, impersonation, aliases, forwarding, quotas and persistence across restart, then runs the Go mailbox and transactional integration tests. It destroys only its own random test project.

## Staging acceptance and cutover

Use [Backend migration 133 and its API guide](https://github.com/Wraplink/backend/blob/main/docs/mail-center.md) first. Provision Platform next, then install the [Web admin module](https://github.com/Wraplink/web/blob/main/docs/mail-center.md). Merging code does not authorize production activation.

| Check | Evidence required before changing production MX |
| --- | --- |
| Transactional regression | Compare verification, password reset, subscription, bandwidth and admin notifications with the baseline. Confirm event tracking and receipt after disabling a test mailbox. |
| External delivery | Exchange messages with independent providers in both directions. Inspect received SPF, DKIM and DMARC results. A local queue ID alone cannot confirm delivery. |
| Domain routing | Verify aliases, local forwarding, unknown recipient rejection, mailbox isolation and the bounce address for the reserved transactional sender. |
| Filtering | Check the resolver used by Rspamd against DNS blocklist requirements. Verify scanner health and fresh definitions when ClamAV is enabled. |
| Recovery | Restore a backup on an isolated host, compare mailbox counts and validate access before allowing delivery. |

Keep the existing MX and previous relay configuration available until these checks pass. If transactional mail regresses, halt cutover and follow the rollback procedure above. Record timestamps, queue IDs and outcomes without retaining message bodies, tokens or attachments.

## Mailbox editor compatibility

Update Backend before Web so management sessions can search eligible administrators. No new environment variables, database migrations, public ports or mail daemon configuration are required. The editor sends quotas in bytes and defaults to 1 GiB. Usage is available only for granted accounts. Domain activation remains a separate operation.

For acceptance, edit a display name and verify that the same mailbox still opens with its aliases, signature, quota, forwarded copy and grants intact. Test a read-only administrator and a sender separately. Verify a message reaches both the original and the copy destination, then confirm a transactional message still arrives via the private relay. Leave credential rotation unchecked during this check.
