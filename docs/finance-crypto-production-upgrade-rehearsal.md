# Finance + crypto release: database rehearsal and upgrade runbook

**Status: NO-GO for production.** Reviewed 2026-12-27. Operator-run commands only; no production mutation, deployment, enabled payment gateway, or funds transfer is authorized. Do not run the deployment/rollback sections until separately approved. This document records the repository review, not a completed production-data rehearsal.

## 1. Release evidence

All six Finance/Crypto PRs are merged: Backend [159](https://github.com/Wraplink/backend/pull/159), [161](https://github.com/Wraplink/backend/pull/161); Web [180](https://github.com/Wraplink/web/pull/180), [184](https://github.com/Wraplink/web/pull/184); Platform [88](https://github.com/Wraplink/platform/pull/88), [90](https://github.com/Wraplink/platform/pull/90). Backend #162 and Edge Agent #88 (affinity) also landed. DNS Control #72, Web #183 and Platform #91 remain open at review time. Keep affinity off; do not merge/deploy those PRs as part of this process.

Main heads reviewed (evidence, **not** fixed checkout commands):

| Repository | Reviewed main SHA | Push CI |
|---|---|---|
| backend | 54f3ffe657daa7ad53a17cb4abfca79e36bed1e0 | CI #51972966536: success |
| web | 60861301662c52e3c26d4832b6b28e341b43719b | CI #51972092229: success |
| platform | 9ebf54c98ffe9d956db539ac023d174f158c5632 | Financial upgrade checks #51972986194: success; DoT deployment checks #51972986200: success; Proxy deployment checks #51972986201: success |
| dns-control | cd12143cb144ca50711567174c288a134157d1d9 | CI #51412891920: success |
| edge-agent | 58ca395971ba1b35bfd708f12619f5e35e58bd43 | CI #51973278900: success |
| edge-proxy | b0483a0bc80b167a9223ea78ca9fe0ca8410f2bf | CI #50618557968: success |

Backend main CI applied migrations, exercised legacy finance upgrade/rollback, concurrent manual review, financial rules, and mocked crypto. Web ran its build and Chromium/WebKit regression suite. Platform finance CI passed the disabled-overlay and SQL preflight tests. DNS Control and Edge Proxy passed their individual CI; Edge Agent passed nftables lifecycle tests. These are synthetic/fixture and component tests, not proof of live fleet or existing customer compatibility. The dedicated combined-release rehearsal steps were skipped on the Backend push workflow; the PR #162 report describes a successful *synthetic* 139/147 restore and combined replay. No production archive, production ledger, deploy credentials, Docker daemon or PostgreSQL tools were accessible to the reviewer. No image was built or pulled here, so no actual tested image digest is available. Record those during the operator rehearsal.

The December 22 production document identified 138 as its target, not proof of the installed version. Its reviewed Backend tree 11ff010a6a4a696d11283ba9ecd2a61849cd9f8d contains 185 SQL files; every corresponding Git blob is unchanged on current main. All 207 current migration paths match scripts/edge-release.sha256; SHA-256 of all 22 fetched SQL files 139–149 matches that manifest. Run the full manifest check locally before any migration. Never regenerate it to hide a mismatch.

## 2. Migration plan

Production baseline is **unknown** until a read-only query or verified snapshot. If clean at 138, the pending sequence is 139–149; at 139, it is 140–149; at 147, it is 148–149; at 148, it is 149. If earlier than 138 or at an unexpected/intermediate/draft version, first inspect the complete pending inventory and schema and approve a baseline-specific plan. Never force a version, skip SQL, change published checksums or run a draft. Verify installed migration *bytes* against the release checkout as well as the version; golang-migrate records version/dirty, not every file checksum.

| Version / stem | Purpose and dependencies |
|---|---|
| 139 factory_reset | Factory reset audit (not Finance). |
| 140 financial_pricing | Currency catalog, opt-in finance settings, methods, rates, prices, immutable audit; uses existing plans and payment method catalog. |
| 141 financial_rules | Tax and fee rules; depends on finance catalog/audit. |
| 142 financial_records | Attempts, captures, refunds, reporting; depends on pricing/rules and existing orders/payments. |
| 143 financial_permissions | Extends existing admin permission constraints; validate legacy permission rows. |
| 144 financial_checkout | Quotes, submissions, tax profiles, capture trigger, price view, bind function; depends on 140–142 and existing receipt/discount/subscription schema. |
| 145 financial_reconciliation | Settlements, report and immutable captured payment/quoted order triggers; depends on captures/quotes. |
| 146 transfer_reservations | Quote/card reservation, receipt guards, normalized unique bank references, updated bind; requires 144 and 145 as well as existing payment_cards and receipts. Check conflicting bank references if finance data already exists. |
| 147 currency_preferences | User preference FK to users and financial_currency (140); follows 146. |
| 148 crypto | Uses quotes/submissions, financial_attempt/refund, discount_codes, users, subscriptions, immutable function and existing receipt path. Creates invoice/transfer/delivery/audit tables and disables existing crypto method; seeds disabled policy. Apply after 147. |
| 149 edge_affinity | Adds disabled edge_settings, binding and audit tables, health/revocation triggers. Apply last; requires existing entitlement, policy revision and agent health schema. |

146 and 147 down scripts lock tables and refuse populated reservations/preferences; 148 down refuses populated invoices, audit or delivery history. Other finance downs also refuse history. 149 down drops affinity data. Routine rollback retains additive tables. Migration 144/146 functions can change subscription price only when invoked by checkout, not on creation. Migration 148 explicitly sets crypto method disabled; no other existing financial row change is expected in the 138/139 baseline upgrade. Compare records, not only sums; confirm actual IRR/Toman and other historical units independently against bank statements. New crypto does not provide signing/payout capability.

## 3. Configuration (disabled release)

Relative to December 22 reviewed sources, Backend .env.example adds WRAPLINK_CRYPTO_ENABLED=false, BTCPAY_URL, BTCPAY_STORE, TRON_RPC_URL, TRON_RECEIVING_ADDRESSES (empty). Platform adds those and empty BTCPAY_API_FILE, BTCPAY_WEBHOOK_FILE. No changed/new Web environment key; finance settings are database-backed. Compose base forces WRAPLINK_CRYPTO_ENABLED="false" and clears BTCPAY_API_FILE, BTCPAY_WEBHOOK_FILE, BTCPAY_API_KEY and BTCPAY_WEBHOOK_SECRET even if .env has stale values. Optional compose.crypto.yml adds the runtime flag, URL/store/RPC/allowlist and Compose secret files at /run/secrets/btcpay_api and /run/secrets/btcpay_webhook. Do NOT include the overlay, configure credentials or enable any switch in this release. Existing card/ISP settings should otherwise be preserved; compare exact flags before/after (ISP is not a new provider). If existing ISP is enabled, investigate with the operator; do not silently change it. Finance switches multicurrency, tax_enabled, fees_enabled default false; all catalog currencies initially disabled. Migration 148 disables the shared method; crypto policy Enabled=false. Migration 149 edge_settings.enabled=false. Do not enable affinity during mixed fleet operation.

Active Finance needs no external FX service (manual rates). Future crypto activation requires separately qualified BTCPay Server and USDt plugin, store-scoped Greenfield token, signed webhook, independent private HTTPS TRON RPC, verified public TRON address allowlist, and compliance/security/operational review. None are required for disabled rollout. No gateway credentials or real addresses in the lab, no external calls. See docs/crypto-payments.md, docs/financial-architecture.md and docs/backup-restore.md.

## 4. Read-only production inventory and secure backup (operator)

Run only from the actual central Platform checkout on the authorized host, in a private shell. Use the existing Compose project; stock name is wraplink. Do not print .env, expanded config, secrets or customer data. Use a mounted encrypted storage location outside Git, with restricted access and enough space. The following commands do not modify database rows or services. A live dump is a consistent snapshot but is not a zero-data-loss rollback point once later writes occur. Schedule actual upgrade backup under a separately approved write freeze.

~~~bash
set -euo pipefail
set +x
umask 077
test -s .env && test -f compose.yml && test -f compose.prod.yml
docker compose ls
read -rp 'Existing central Compose project name: ' PROJECT
test -n "$PROJECT"
C=(docker compose --env-file .env -p "$PROJECT" -f compose.yml -f compose.prod.yml)
PGID=$("${C[@]}" ps -q postgres)
[[ -n "$PGID" && "$PGID" != *$'\n'* ]]
test "$(docker inspect -f '{{.State.Running}}' "$PGID")" = true
db() { docker exec -i "$PGID" sh -ec 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" "$@"' sh "$@"; }
db -c 'BEGIN READ ONLY; SELECT version,dirty FROM schema_migrations; SHOW server_version; SELECT method,enabled FROM payment_method_settings ORDER BY method; COMMIT;'
read -rp 'Existing absolute encrypted backup parent: ' BACKUP_PARENT
[[ "$BACKUP_PARENT" == /* && -d "$BACKUP_PARENT" && -w "$BACKUP_PARENT" ]]
SAVE=$(mktemp -d "$BACKUP_PARENT/wraplink-db-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
df -h "$SAVE"
db -Atc 'SELECT version,dirty FROM schema_migrations' > "$SAVE/schema_migrations.txt"
[[ "$(cat "$SAVE/schema_migrations.txt")" =~ ^[0-9]+\|f$ ]]
db -Atc 'SHOW server_version' > "$SAVE/postgres-version.txt"
for r in . services/backend services/web services/dns-control services/edge-agent services/edge-proxy; do
  if git -C "$r" rev-parse --is-inside-work-tree >/dev/null 2>&1; then printf '%s ' "$r"; git -C "$r" rev-parse HEAD; fi
done > "$SAVE/source-revisions.txt"
for s in postgres backend web; do
  id=$("${C[@]}" ps -q "$s")
  test -n "$id"
  image=$(docker inspect -f '{{.Image}}' "$id")
  printf '%s ' "$s"
  docker image inspect -f '{{.Id}} {{json .RepoDigests}}' "$image"
done > "$SAVE/image-identities.txt"
# Keep the installed migration file hashes; compare them against reviewed main before rollout.
(cd services/backend && sha256sum migrations/*.sql) > "$SAVE/installed-migrations.sha256"
# The client in the running Postgres container matches the current server major.
docker exec -i "$PGID" sh -ec 'exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$SAVE/postgres.dump.partial"
test -s "$SAVE/postgres.dump.partial"
docker exec -i "$PGID" pg_restore --list < "$SAVE/postgres.dump.partial" > "$SAVE/postgres.toc"
mv "$SAVE/postgres.dump.partial" "$SAVE/postgres.dump"
(cd "$SAVE" && sha256sum postgres.dump > SHA256SUMS && sha256sum -c SHA256SUMS)
printf 'Backup at %s; replicate encrypted off-host and verify checksum there.\n' "$SAVE"
~~~

Use approved database authentication if local socket authentication differs; do not expose passwords in command history or output. Save role/extension/ACL metadata as necessary for authentic disaster recovery; custom dump is not a cluster-wide roles/PITR backup. The stock scripts/backup.sh additionally archives named mail and DNS spool volumes, config and optional TLS material; these archives may contain sensitive material and require encryption. Never use the stock scripts/restore.sh in the rehearsal: it targets existing Compose production and replaces objects/volumes.

Retain the raw archive only in approved protected storage. Make an operator-approved sanitized copy in a separate isolated controlled environment before moving it to a rehearsal host. Mask direct and indirect identifiers, IPs, passwords/tokens, OAuth and session secrets, bank/card details, payment references and binary receipts, mail/tickets, free-text and gateway material consistently, retaining FK relationships, status, amounts, currencies, dates and edge cases as permitted. Verify no secrets or PII remain; the sanitized archive itself is still sensitive. Sanitization may change values: compare the sanitized baseline with its own migrated copy, not raw-production hashes. An approved finance operator separately reconciles production totals against bank statements. Never upload the raw archive or any secret to a chat, Git, or CI. Record original archive provenance, sanitization procedure, approved scope, detached SHA-256, snapshot time and schema version at handoff. Only a sanitized production-derived archive qualifies for production restore rehearsal.

## 5. Isolated PostgreSQL rehearsal (operator; authorized once safe archive is available)

Use a **separate lab host/Docker context**, never the production context. No production volumes, .env, TLS, ports, credentials, agent tokens or routes. Pull images before connecting services to a Docker internal network. Do not mount the Docker socket. Confirm available RAM/disk and that the dump is trusted and sanitized. Use PostgreSQL 17 for the stock stack, or the actual matching production major if different (review separately). This procedure performs a real restore and each pending migration; existing CI's empty-db script is not a substitute.

~~~bash
set -euo pipefail
set +x
umask 077
docker context show
read -rp 'Confirm you are on an isolated NON-production host/context (type LAB): ' confirm
[[ "$confirm" == LAB ]]
read -rp 'Absolute sanitized archive path: ' DUMP
[[ "$DUMP" == /* && -s "$DUMP" ]]
read -rp 'Reviewed SHA-256 of sanitized archive: ' EXPECTED
[[ "$EXPECTED" =~ ^[a-fA-F0-9]{64}$ ]]
printf '%s  %s\n' "$EXPECTED" "$DUMP" | sha256sum -c -
read -rp 'Absolute lab workspace (empty or dedicated, encrypted): ' LABROOT
[[ "$LABROOT" == /* && -d "$LABROOT" && -w "$LABROOT" ]]
LAB=$(mktemp -d "$LABROOT/finance-rehearsal-XXXXXX")
mkdir "$LAB/evidence"
cd "$LAB"
git clone --branch main --single-branch https://github.com/Wraplink/platform.git platform
mkdir -p platform/services
for r in backend web; do git clone --branch main --single-branch "https://github.com/Wraplink/$r.git" "platform/services/$r"; done
for r in platform platform/services/backend platform/services/web; do printf '%s ' "$r"; git -C "$r" rev-parse HEAD; done | tee "$LAB/evidence/main-revisions.txt"
(cd platform/services/backend && bash scripts/check-edge-release.sh)
cp platform/services/backend/scripts/edge-release.sha256 "$LAB/evidence/"
# If main changed since the review, stop and review the delta; no pinned release checkout.
docker pull postgres:17-alpine
docker pull migrate/migrate:v4.18.3
docker pull curlimages/curl:latest
PGIMG=$(docker image inspect postgres:17-alpine -f '{{.Id}}')
MIGIMG=$(docker image inspect migrate/migrate:v4.18.3 -f '{{.Id}}')
CURLIMG=$(docker image inspect curlimages/curl:latest -f '{{.Id}}')
docker image inspect -f '{{.Id}} {{json .RepoDigests}}' "$PGIMG" "$MIGIMG" "$CURLIMG" > "$LAB/evidence/tool-images.txt"
NET="wl-finance-lab-$(basename "$LAB")"
PG="$NET-pg"
PASS=$(openssl rand -hex 32)
docker network create --internal "$NET"
docker run -d --name "$PG" --network "$NET" --network-alias postgres -e POSTGRES_USER=lab -e POSTGRES_DB=lab -e POSTGRES_PASSWORD="$PASS" "$PGIMG"
for i in $(seq 1 60); do docker exec "$PG" pg_isready -U lab -d lab && break; sleep 2; done
docker exec "$PG" pg_isready -U lab -d lab
sql() { docker exec -i "$PG" psql -X -qAt -v ON_ERROR_STOP=1 -U lab -d "$1" "${@:2}"; }
docker exec -i "$PG" pg_restore --list < "$DUMP" > "$LAB/evidence/restore.toc"
start=$SECONDS
docker exec -i "$PG" pg_restore --exit-on-error --single-transaction --no-owner --no-acl -U lab -d lab < "$DUMP"
echo "restore_seconds=$((SECONDS-start))" | tee "$LAB/evidence/restore-timing.txt"
baseline=$(sql lab -c 'SELECT version,dirty FROM schema_migrations')
printf '%s\n' "$baseline" | tee "$LAB/evidence/baseline.txt"
[[ "$baseline" =~ ^(138|139|147|148|149)\|f$ ]] || { echo 'Unreviewed or dirty baseline: stop for separate plan'; exit 1; }
BASE=${baseline%|f}
# Verify restored baseline matches the authorized snapshot metadata. If 139, verify it is factory reset, not draft finance.
if (( BASE <= 139 )); then
  test "$(sql lab -c "SELECT to_regclass('financial_currency') IS NULL AND to_regclass('crypto_settings') IS NULL AND to_regclass('network_edge_affinity') IS NULL")" = t
  if (( BASE == 139 )); then
    test "$(sql lab -c "SELECT to_regclass('factory_reset_audit') IS NOT NULL")" = t
  fi
fi
if (( BASE >= 147 )); then
  test "$(sql lab -c "SELECT to_regclass('factory_reset_audit') IS NOT NULL AND to_regclass('financial_preference') IS NOT NULL AND to_regclass('financial_reservation') IS NOT NULL")" = t
fi
# The standard initial rollout must not already contain active financial/crypto switches.
# If any existing financial/crypto records or switches are populated, obtain baseline-specific review before proceeding.
sql lab -c 'SELECT method,enabled FROM payment_method_settings ORDER BY method' > "$LAB/evidence/methods.before"
for f in platform/services/backend/migrations/*.up.sql; do
  n=$(basename "$f"); n=${n%%_*}
  if (( 10#$n > BASE )); then printf '%s\n' "$(basename "$f")"; fi
done | tee "$LAB/evidence/pending.txt"
# Additional lab backup now proves an independent restore path, not only the imported archive.
docker exec "$PG" pg_dump -U lab -d lab -Fc > "$LAB/baseline.dump"
(cd "$LAB" && sha256sum baseline.dump > evidence/baseline.sha256 && sha256sum -c evidence/baseline.sha256)
~~~

Before migration, confirm the snapshot date, user/financial volume and sanitization coverage with the owner. Capture a per-row canonical SHA-256 multiset of core legacy data. The hashes are private. Equal totals alone cannot identify row swaps or deleted and recreated records. Keep all application writers stopped during comparisons; SQL output uses sorted row hashes, not cleartext.

~~~bash
snapshot() {
  local database=$1 out=$2 table exists
  mkdir -p "$out"
  for table in users plans user_subscriptions payments discount_codes discount_redemptions wallet_accounts wallet_transactions wallet_deposits card_transfer_receipts payment_cards payment_method_settings; do
    exists=$(sql "$database" -c "SELECT to_regclass('public.$table') IS NOT NULL")
    test "$exists" = t || { echo "Missing $table"; return 1; }
    if [[ "$table" == payment_method_settings ]]; then
      # Only intentional upgrade difference: disable crypto, compare all other fields including card/ISP flags.
      sql "$database" -c "SELECT encode(sha256(convert_to((CASE WHEN t.method='crypto' THEN to_jsonb(t)-'enabled' ELSE to_jsonb(t) END)::text,'UTF8')),'hex') FROM public.payment_method_settings t ORDER BY 1" > "$out/$table.sha256"
    else
      sql "$database" -c "SELECT encode(sha256(convert_to(to_jsonb(t)::text,'UTF8')),'hex') FROM public.$table t ORDER BY 1" > "$out/$table.sha256"
    fi
    sql "$database" -c "SELECT count(*) FROM public.$table" > "$out/$table.count"
  done
  sql "$database" -f - < platform/scripts/financial-inventory.sql > "$out/financial-inventory.csv"
}
snapshot lab "$LAB/evidence/before"
# If baseline already includes Finance, capture existing finance/crypto base tables as well, before/after by table;
# any nonempty records or schema differences require reviewed table/column-level comparisons, not automatic approval.
sql lab -c "SELECT tablename FROM pg_tables WHERE schemaname='public' AND (tablename LIKE 'financial_%' OR tablename LIKE 'crypto_%') ORDER BY 1" > "$LAB/evidence/existing-finance-tables"
while IFS= read -r table; do
  [[ "$table" =~ ^[a-z_]+$ ]]
  sql lab -c "SELECT encode(sha256(convert_to(to_jsonb(t)::text,'UTF8')),'hex') FROM public.$table t ORDER BY 1" > "$LAB/evidence/before/$table.sha256"
done < "$LAB/evidence/existing-finance-tables"
# Baseline constraints/index inventory: record exceptions before approving upgrade.
sql lab -c "SELECT conrelid::regclass,conname FROM pg_constraint WHERE NOT convalidated ORDER BY 1,2" > "$LAB/evidence/unvalidated.before"
sql lab -c "SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid OR NOT indisready ORDER BY 1" > "$LAB/evidence/invalid-index.before"
MIGRATIONS="$LAB/platform/services/backend/migrations"
migrate_lab() { docker run --rm --network "$NET" --mount "type=bind,src=$MIGRATIONS,dst=/migrations,readonly" "$MIGIMG" -path /migrations -database "postgres://lab:$PASS@postgres:5432/lab?sslmode=disable" "$@"; }
for version in $(seq "$((BASE+1))" 149); do
  start=$SECONDS
  migrate_lab up 1
  state=$(sql lab -c 'SELECT version,dirty FROM schema_migrations')
  printf '%s\t%s seconds\t%s\n' "$version" "$((SECONDS-start))" "$state" | tee -a "$LAB/evidence/migration-timings.tsv"
  test "$state" = "$version|f"
done
test "$(sql lab -c 'SELECT version,dirty FROM schema_migrations')" = '149|f'
snapshot lab "$LAB/evidence/after"
while IFS= read -r table; do
  sql lab -c "SELECT encode(sha256(convert_to(to_jsonb(t)::text,'UTF8')),'hex') FROM public.$table t ORDER BY 1" > "$LAB/evidence/after/$table.sha256"
done < "$LAB/evidence/existing-finance-tables"
diff -ru "$LAB/evidence/before" "$LAB/evidence/after"
sql lab -f - < platform/scripts/financial-preflight.sql > "$LAB/evidence/finance-preflight.txt"
test "$(sql lab -c "SELECT count(*)=1 AND bool_and(policy->'Enabled'='false'::jsonb) FROM crypto_settings")" = t
test "$(sql lab -c "SELECT enabled IS FALSE FROM payment_method_settings WHERE method='crypto'")" = t
test "$(sql lab -c "SELECT edge_settings->'enabled'='false'::jsonb FROM network_domain_policy_revision WHERE singleton")" = t
sql lab -c 'SELECT method,enabled FROM payment_method_settings ORDER BY method' > "$LAB/evidence/methods.after"
sql lab -c "SELECT conrelid::regclass,conname FROM pg_constraint WHERE NOT convalidated ORDER BY 1,2" > "$LAB/evidence/unvalidated.after"
sql lab -c "SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid OR NOT indisready ORDER BY 1" > "$LAB/evidence/invalid-index.after"
diff -u "$LAB/evidence/unvalidated.before" "$LAB/evidence/unvalidated.after"
diff -u "$LAB/evidence/invalid-index.before" "$LAB/evidence/invalid-index.after"
sql lab -c "SELECT c.relname, i.relname, pg_get_indexdef(i.oid) FROM pg_index x JOIN pg_class c ON c.oid=x.indrelid JOIN pg_class i ON i.oid=x.indexrelid WHERE c.relname LIKE 'financial_%' OR c.relname LIKE 'crypto_%' ORDER BY 1,2" > "$LAB/evidence/new-indexes.txt"
sql lab -c "SELECT conrelid::regclass,conname,pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid::regclass::text LIKE 'financial_%' OR conrelid::regclass::text LIKE 'crypto_%' ORDER BY 1,2" > "$LAB/evidence/new-constraints.txt"
docker exec "$PG" pg_dump -U lab -d lab -Fc > "$LAB/upgraded.dump"
(cd "$LAB" && sha256sum upgraded.dump > evidence/upgraded.sha256 && sha256sum -c evidence/upgraded.sha256)
~~~

If migration fails or becomes dirty, stop, preserve logs, original snapshot and failed DB; do not force the migration. Review targeted constraints, FKs, triggers, unique indexes, normalized bank references, row/ledger reconciliation and amount units. Record actual restore/migration duration, DB size, lock time and mismatch investigation; approval requires documented zero unexplained differences. Existing finance data may require more granular comparison if a migration legitimately changes columns. This script deliberately fails rather than masking differences.

## 6. Application tests and rollback rehearsal (isolated only)

Build from main checked out above, recording actual revisions and image IDs/RepoDigests. Build requires normal package/registry access; runtime remains on the internal network with no egress. Never copy production .env. Create disposable random credentials only. Use sanitized identities and mock payment/review fixtures; do not send OTP/email, call a live mail/payment provider or move funds. Use a separate isolated database for write tests so the migration comparison above remains untouched.

~~~bash
cd "$LAB/platform"
docker build -f docker/go.Dockerfile --build-arg MAIN_PACKAGE=./cmd/api -t "$NET-backend:reviewed" services/backend
docker build --build-arg NEXT_PUBLIC_API_BASE_URL= -t "$NET-web:reviewed" services/web
BACKIMG=$(docker image inspect "$NET-backend:reviewed" -f '{{.Id}}')
WEBIMG=$(docker image inspect "$NET-web:reviewed" -f '{{.Id}}')
docker image inspect -f '{{.Id}} {{json .RepoDigests}}' "$BACKIMG" "$WEBIMG" > "$LAB/evidence/app-images.txt"
# Local builds may have no RepoDigest; record content-addressed image ID and archive the image for rollback.
docker image save "$BACKIMG" "$WEBIMG" > "$LAB/tested-images.tar"
sha256sum "$LAB/tested-images.tar" > "$LAB/evidence/tested-images.sha256"
docker exec "$PG" createdb -U lab app_test
docker exec -i "$PG" pg_restore --exit-on-error --single-transaction --no-owner --no-acl -U lab -d app_test < "$LAB/upgraded.dump"
# Minimal fresh environment; no live credentials, node access, mail or provider URLs.
cat > "$LAB/lab.env" <<ENV
APP_ENV=development
FRONTEND_URL=http://web:3000
JWT_SECRET=$(openssl rand -hex 48)
SECURE_COOKIES=false
COOKIE_DOMAIN=
PAYMENTS_DEV_SETTLEMENT_KEY=$(openssl rand -hex 48)
NETWORK_USAGE_INGEST_KEY=$(openssl rand -hex 48)
NETWORK_CONTROL_SYNC_KEY=$(openssl rand -hex 48)
DNS_CONTROL_API_URL=http://dns-control:8080
DNS_CONTROL_API_TOKEN=$(openssl rand -hex 48)
WRAPLINK_CRYPTO_ENABLED=false
WRAPLINK_PROXY_ENABLED=false
WRAPLINK_EMAIL_NOTIFICATIONS_ENABLED=false
ENV
chmod 600 "$LAB/lab.env"
docker run -d --name "$NET-backend" --network "$NET" --network-alias backend --env-file "$LAB/lab.env" -e "DATABASE_URL=postgres://lab:$PASS@postgres:5432/app_test?sslmode=disable" --mount "type=bind,src=$LAB/platform/config/backend.yml,dst=/etc/wraplink/backend.yml,readonly" "$BACKIMG" -config /etc/wraplink/backend.yml
docker run -d --name "$NET-web" --network "$NET" --network-alias web -e NODE_ENV=production -e BACKEND_INTERNAL_URL=http://backend:7080 -e NEXT_PUBLIC_API_BASE_URL= "$WEBIMG"
# Check with an internal client, no host ports. If startup fails, inspect lab-only logs locally, do not set live credentials.
docker run --rm --network "$NET" "$CURLIMG" -fsS --retry 15 --retry-connrefused --retry-delay 2 http://backend:7080/health/live
docker run --rm --network "$NET" "$CURLIMG" -fsS http://backend:7080/api/v1/payment-methods > "$LAB/evidence/payment-methods.json"
docker run --rm --network "$NET" "$CURLIMG" -fsS --retry 10 --retry-connrefused http://web:3000/ >/dev/null
~~~

The minimal lab runtime is a proposed harness, not yet executed; validate startup settings against main and adapt only with dummy credentials. Test actual legacy authenticated login, existing active and queued subscriptions, orders/history, discounts (fixed/percentage, ownership/redemption limits), plan and wallet amounts, existing card checkout and receipt review, refund recording, old and new permissions, Persian/English and currency display. Confirm crypto absent from checkout, disabled probes/webhook cannot initiate settlement, no secret mounts, no real provider traffic. Compare expected state transitions using synthetic transactions in app_test. For network compatibility use mock or isolated DNS Control, Edge Agent and Proxy with fresh credentials; exercise Gaming/Developer/Proxy authorization, policy sync, registration, DNS A/AAAA, quota/accounting, and existing mode behavior with affinity disabled. Component CI is not this cross-stack acceptance. Do not connect lab to production agents, domains or users.

Rehearse application rollback with the actual pre-upgrade Backend/Web images exported from authorized storage (no production config or secrets). Retain their IDs and compatible config in private storage. First test old Web with new Backend; then old Backend with upgraded DB on its **disposable copy**, never on production. Require representative legacy read/write tests and no incompatible schema or records. If incompatible, stop and plan forward fix or qualified restoration; do not assume additive means compatible. No schema down against retained financial data.

Rehearse restore of the pre-upgrade backup into a separate empty lab DB:

~~~bash
cd "$LAB"
(cd "$LAB" && sha256sum -c evidence/baseline.sha256)
docker exec "$PG" createdb -U lab rollback_test
start=$SECONDS
docker exec -i "$PG" pg_restore --exit-on-error --single-transaction --no-owner --no-acl -U lab -d rollback_test < "$LAB/baseline.dump"
echo "rollback_restore_seconds=$((SECONDS-start))" | tee "$LAB/evidence/rollback-timing.txt"
test "$(sql rollback_test -c 'SELECT version,dirty FROM schema_migrations')" = "$baseline"
# snapshot helper expects paths relative to LAB.
snapshot rollback_test "$LAB/evidence/rollback-restore"
while IFS= read -r table; do
  sql rollback_test -c "SELECT encode(sha256(convert_to(to_jsonb(t)::text,'UTF8')),'hex') FROM public.$table t ORDER BY 1" > "$LAB/evidence/rollback-restore/$table.sha256"
done < "$LAB/evidence/existing-finance-tables"
diff -ru "$LAB/evidence/before" "$LAB/evidence/rollback-restore"
~~~

Run the old images with fresh lab settings, change DATABASE_URL to rollback_test, run legacy smoke tests, compare final state to test expectations. The commands below assume old image archives have been verified and contain the previously deployed image IDs. The old Backend must support the shown config layout; use its sanitized compatible config if not. The setup starts old Web against the current Backend first, then old Backend against app_test (disposable upgraded DB); after verifying that compatibility, repeat against rollback_test.

~~~bash
read -rp 'Absolute verified old image archive: ' OLD_ARCHIVE
test -s "$OLD_ARCHIVE"
# Verify archive checksum against the independent operator-provided digest prior to load.
read -rp 'Expected SHA-256: ' OLD_ARCHIVE_SHA
[[ "$OLD_ARCHIVE_SHA" =~ ^[a-fA-F0-9]{64}$ ]]
printf '%s  %s\n' "$OLD_ARCHIVE_SHA" "$OLD_ARCHIVE" | sha256sum -c -
docker image load -i "$OLD_ARCHIVE"
read -rp 'Recorded old Backend image ID (sha256:...): ' OLDBACK
read -rp 'Recorded old Web image ID (sha256:...): ' OLDWEB
[[ "$OLDBACK" =~ ^sha256:[a-f0-9]{64}$ && "$OLDWEB" =~ ^sha256:[a-f0-9]{64}$ ]]
docker image inspect -f '{{.Id}} {{json .RepoDigests}}' "$OLDBACK" "$OLDWEB" > "$LAB/evidence/rollback-image-ids.txt"
docker rm -f "$NET-web"
docker run -d --name "$NET-web" --network "$NET" --network-alias web -e NODE_ENV=production -e BACKEND_INTERNAL_URL=http://backend:7080 -e NEXT_PUBLIC_API_BASE_URL= "$OLDWEB"
docker run --rm --network "$NET" "$CURLIMG" -fsS --retry 10 --retry-connrefused http://web:3000/ >/dev/null
# Verify old Web + current Backend legacy smoke tests before replacing Backend.
docker rm -f "$NET-backend"
old_backend_lab() {
  local target=$1
  docker run -d --name "$NET-backend" --network "$NET" --network-alias backend --env-file "$LAB/lab.env" -e "DATABASE_URL=postgres://lab:$PASS@postgres:5432/$target?sslmode=disable" --mount "type=bind,src=$LAB/platform/config/backend.yml,dst=/etc/wraplink/backend.yml,readonly" "$OLDBACK" -config /etc/wraplink/backend.yml
  docker run --rm --network "$NET" "$CURLIMG" -fsS --retry 15 --retry-connrefused http://backend:7080/health/live
}
old_backend_lab app_test
# Verify old Web/Backend precisely against upgraded disposable DB. On failure do not claim application rollback works.
docker rm -f "$NET-backend"
old_backend_lab rollback_test
# Verify old Web/Backend against imported baseline copy and record evidence.
~~~

 If a schema-down rehearsal is additionally desired, use a new disposable clone and migrate down one at a time in descending order (149 → 148 → …); record refusals on populated tables as expected safety behavior, never delete history to make a downgrade pass. Then replay forward. No production rollback is authorized. Retain private logs/evidence before removing only lab-specific resources; do not use Docker system prune or global volume deletion.

## 7. Proposed production deployment — NOT AUTHORIZED

Only after signed-off restore/replay, actual old-image compatibility, financial reconciliation, current-main CI, artifact identities, maintenance and fleet review. Repeat source/image review if main has moved. Do not deploy from an arbitrary SHA; use main, record actual reviewed hashes and tested image identities, and stop if they diverge. The release is not a general affinity rollout. Check each actual host topology and overlay order, existing custom files, project name, named volumes, old credentials and current active traffic. Do not omit installed overlays or recreate PostgreSQL, mail, nginx, DNS Control or agents unintentionally. Existing remote DNS Control/Edge Agent/Edge Proxy must pass compatibility tests before this maintenance. If affinity changes have not all merged, leave disabled and do not roll the fleet solely for finance.

On the central host, after the backup procedure above, preserve the known-good service images and configuration in encrypted storage. The following stock-architecture commands assume the existing Platform source build with independent checkouts under services/. Save the exact files from the currently running container labels; explicitly preserve extra DNS, DoT, mail/AV and site-specific overlays. Never add compose.crypto.yml.

~~~bash
# Only after separate DEPLOY approval, on the existing central root, with SAVE and PROJECT from section 4.
set -euo pipefail
set +x
umask 077
test -s "$SAVE/postgres.dump"
(cd "$SAVE" && sha256sum -c SHA256SUMS)
for s in backend web; do
  id=$("${C[@]}" ps -q "$s")
  test -n "$id"
  docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$id" > "$SAVE/$s.compose-files"
  cat "$SAVE/$s.compose-files"
  old=$(docker inspect -f '{{.Image}}' "$id")
  tag="wraplink-recovery/$s:$(basename "$SAVE" | tr '[:upper:]' '[:lower:]')"
  docker tag "$old" "$tag"
  printf '%s\n' "$tag" > "$SAVE/$s.rollback-tag"
done
docker image save "$(cat "$SAVE/backend.rollback-tag")" "$(cat "$SAVE/web.rollback-tag")" > "$SAVE/previous-app-images.tar"
sha256sum "$SAVE/previous-app-images.tar" > "$SAVE/previous-app-images.sha256"
tar -czf "$SAVE/previous-config.tgz" .env config
# Do not discard any local changes; stop if dirty.
for r in . services/backend services/web; do
  test -z "$(git -C "$r" status --porcelain)"
  git -C "$r" switch main
  git -C "$r" pull --ff-only origin main
  printf '%s ' "$r"
  git -C "$r" rev-parse HEAD
done | tee "$SAVE/release-revisions.txt"
(cd services/backend && bash scripts/check-edge-release.sh)
(cd services/backend && sha256sum --quiet -c "$SAVE/installed-migrations.sha256")
# Reconstruct deployed overlays from actual container labels, preserving their order.
# Different lists or nonstock files require topology-specific operator review.
cmp "$SAVE/backend.compose-files" "$SAVE/web.compose-files"
IFS=, read -r -a deployed_files < "$SAVE/backend.compose-files"
files=()
for f in "${deployed_files[@]}"; do
  test -f "$f"
  case "$(basename "$f")" in
    compose.yml|compose.prod.yml|compose.dns.yml|compose.dot.yml|compose.mail.yml|compose.mail-av.yml) ;;
    *) echo "Unexpected overlay: $f; stop and review (crypto overlay not allowed)" >&2; exit 1 ;;
  esac
  test "$(realpath "$(dirname "$f")")" = "$(pwd -P)"
  files+=(-f "$f")
done
[[ " ${deployed_files[*]} " == *compose.yml* && " ${deployed_files[*]} " == *compose.prod.yml* ]]
C=(docker compose --env-file .env -p "$PROJECT" "${files[@]}")
"${C[@]}" config --quiet
"${C[@]}" config --format json | python3 -c 'import json,sys; e=json.load(sys.stdin)["services"]["backend"]["environment"]; assert str(e.get("WRAPLINK_CRYPTO_ENABLED")).lower()=="false"; assert all(not e.get(k) for k in ("BTCPAY_API_FILE","BTCPAY_WEBHOOK_FILE","BTCPAY_API_KEY","BTCPAY_WEBHOOK_SECRET"))'
"${C[@]}" config --format json | python3 scripts/check-accounting.py
"${C[@]}" build backend web
# Verify image IDs/digests against the tested artifacts; if fresh build differs, qualify that exact build in isolation.
"${C[@]}" config --images > "$SAVE/release-image-names.txt"
docker image ls --digests --no-trunc > "$SAVE/local-image-inventory.txt"
# STOP HERE until write freeze/maintenance and backup are re-confirmed.
~~~

Before execution, freeze new payments, orders, admin configuration and other DB writers; drain affected traffic/settle quota and review pending receipts. Coordinate remote nodes and scheduled jobs, not only Web. Use a final backup at the freeze point and verify off-host. Confirm schema version/dirty and planned migration sequence match the successful rehearsal, no unexpected DB sessions, and that there is no competing migrator. Keep the previous binaries available. Use the same Compose argument array initialized above, correct overlays and verified image targets. The following are explicit, **future** maintenance commands, not executed:

~~~bash
# Only during approved maintenance; all writers must already be frozen/drained.
"${C[@]}" stop web backend
# Do not stop, recreate or remove postgres. The documented migration runner mounts services/backend/migrations.
"${C[@]}" run --rm --no-deps migrate
test "$(db -Atc 'SELECT version,dirty FROM schema_migrations')" = '149|f'
db -f - < scripts/financial-preflight.sql
test "$(db -Atc "SELECT count(*)=1 AND bool_and(policy->'Enabled'='false'::jsonb) FROM crypto_settings")" = t
test "$(db -Atc "SELECT edge_settings->'enabled'='false'::jsonb FROM network_domain_policy_revision WHERE singleton")" = t
# migrate ran explicitly and passed; avoid repeating dependencies or recreating postgres/mail/DNS.
"${C[@]}" up -d --no-deps --no-build backend
curl --fail --silent --show-error --retry 15 --retry-connrefused --retry-delay 2 http://127.0.0.1:7080/health/live
curl --fail --silent --show-error http://127.0.0.1:7080/api/v1/payment-methods
"${C[@]}" up -d --no-deps --no-build web
curl --fail --silent --show-error --retry 10 --retry-connrefused http://127.0.0.1:3000/ >/dev/null
"${C[@]}" ps
~~~

Adjust health ports to current BACKEND_PORT/WEB_PORT, if set. Before reopening, record actual running image IDs and RepoDigests, schema, invariant checks, backend and Web health; compare users/subscriptions/orders/payment history/discounts and wallet balances to preflight. Confirm card is unchanged, crypto unavailable, disabled financial switches, affinity disabled; compare certificate, Nginx upstream, DNS policy revision, agent heartbeats, existing DNS query resolution and quota/accounting, proxy endpoints/authorization and known unaffected traffic (no fault injection). Inspect logs privately for errors, migration lock or elevated latency. Do not execute real payment or alter enabled methods as part of health checks. Measure RTO/RPO against acceptance criteria agreed before deployment. Reopen traffic only after authorized acceptance.

## 8. Proposed rollback — not authorized

Stop rollout for migration failure, dirty state, unexplained financial differences, missing image, failing login/order/card path, DNS/proxy regression or unexpectedly enabled crypto/affinity. Stop new writers and preserve evidence. If migration fails before application recreation, keep previous version only if schema compatibility proven; dirty ledger requires operator reconciliation, never force. Prefer application rollback with the migrated schema retained. Use old Web first, and old Backend only after verified compatibility with retained schema and no outstanding new-feature operations; keep checkout disabled. Reuse previous config and exact backup images, not an unreviewed pull of main. For each service restore its approved config if needed. Example override (reviewed existing Compose files plus this last):

~~~bash
# Only after rollback approval and compatibility check, using the same C array and SAVE.
cat > "$SAVE/rollback-images.yml" <<YAML
services:
  backend:
    image: $(cat "$SAVE/backend.rollback-tag")
  web:
    image: $(cat "$SAVE/web.rollback-tag")
YAML
ROLL=("${C[@]}" -f "$SAVE/rollback-images.yml")
"${ROLL[@]}" config --quiet
"${ROLL[@]}" up -d --no-deps --no-build --pull never web
curl -fsS http://127.0.0.1:3000/ >/dev/null
# Only if old Backend was tested against this exact upgraded schema.
"${ROLL[@]}" up -d --no-deps --no-build --pull never backend
curl -fsS http://127.0.0.1:7080/health/live
~~~

Use docker image load from the verified encrypted previous-app-images archive if the tags are absent (record loaded IDs). Restore to a fresh isolated recovery instance first. Restoring any production backup over a running database would rewind unrelated user actions and transactions; only under separately approved disaster recovery, write freeze, reconciled payments/entitlements since snapshot, tested RPO and restore plan. Never drop populated finance or crypto tables or force migration down. Existing backup-restore.md has the destructive full restore procedure; do not execute it without separate authorization and verified volume scope.

## 9. Acceptance gate and evidence

- [x] Six Finance/Crypto PRs merged and current component CI green.
- [x] 139–149 source/dependency review, manifest inventory and pending-file checksum review.
- [x] Disabled default and optional crypto overlay review.
- [ ] Actual production schema version/dirty/installed hashes confirmed, exact pending list determined.
- [ ] Authorized sanitized production-derived archive, provenance, checksum and secure storage confirmed.
- [ ] Real isolated restore and migration 139–149 (as applicable), individual timings and lock behavior recorded.
- [ ] Zero unexplained per-row, financial aggregate, constraint/index, permission or reconciliation differences; actual units verified.
- [ ] Exact revision/image identities and tested binaries archived; old Web/Backend rollback and independent restore pass.
- [ ] Isolated full-stack compatibility and live acceptance plan approved; existing payment methods and DNS/Edge/Proxy behavior preserved.
- [ ] Operator reviews actual production overlays, freeze, independent backup, rollback and maintenance plan.
- [ ] Explicit production deployment approval. Crypto/affinity activation is a separate gate and not included.

**NO-GO** until these gates pass. Return only non-sensitive evidence (baseline/dirty, pending versions, pass/fail and migration/restore timings, source revisions, image IDs/digests, discrepancy counts). Do not share raw dumps, financial totals, customer hashes, secrets or rendered configuration in the release PR. This is a prepared procedure, not a claim that the production restore, application test or rollback was executed.
