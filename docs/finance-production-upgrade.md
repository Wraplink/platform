# Finance and cryptocurrency release — production upgrade and recovery

See the [secure database rehearsal toolkit](financial-rehearsal.md) for inspection, backup, sanitization and offline recovery tests.

**Assessment (updated 2026-12-31): NO-GO for further production deployment or cryptocurrency activation.** The six finance/crypto PRs and cancellation safeguard #163 are merged; repository CI evidence is recorded below. The owner authorized isolated backup/restore/migration rehearsal only, not production deployment, changes to production PostgreSQL, cryptocurrency activation or transfers. The owner confirmed that there is no sanitized production archive yet. Only synthetic data has been exercised locally. Run individual blocks, not the entire document.

Operator-reported production baseline: PostgreSQL 17.12, schema 150, dirty=false;
the crypto payment method and crypto settings policy are both disabled. This historical procedure targets Backend #167 at schema 150 only.
**Stop before using its maintenance commands with Backend #168 or later.**
For #168 the only pending change on clean 150 is [migration 151](edge-release.md#route-revision-hotfix-candidate-backend-168). Never replay 150. A clean ledger is not proof of record integrity, deployed image
identity, runtime gates or provider readiness. Future main changes require a
fresh review.

## 1. Release evidence

Release source is **main**. The following are observed GitHub main revisions and their CI evidence, not locally built or production-tested images. If main advances, review the delta, rerun CI and refresh the rehearsal; do not silently substitute newer source or images.

| Repo | Observed main revision | Main CI |
|---|---|---|
| Backend | d010477e2687b4939915f83bdd69317f2a707a7e | [52904752442](https://github.com/Wraplink/backend/actions/runs/52904752442) passed |
| Web | 20abca186b4946c4ce83016a4673a14791abd36a | [52904947578](https://github.com/Wraplink/web/actions/runs/52904947578) passed |
| Platform | 6b35936e1699af7f6708d69e54b450a6f47e9892 | [52774988273](https://github.com/Wraplink/platform/actions/runs/52774988273) passed |
| DNS Control | dc4deba34bbab2a9a513a312dd765b22ceac1b2c | [52120261375](https://github.com/WrapLink/dns-control/actions/runs/52120261375) passed |
| Edge Agent | 58ca395971ba1b35bfd708f12619f5e35e58bd43 | [51973278900](https://github.com/WrapLink/edge-agent/actions/runs/51973278900) passed |
| Edge Proxy | e67e42715e512a3af9fcd6e302eca5b4b3d3c3f2 | [52774567728](https://github.com/Wraplink/edge-proxy/actions/runs/52774567728) passed |

Confirmed merged: Backend [#159](https://github.com/WrapLink/backend/pull/159), [#161](https://github.com/WrapLink/backend/pull/161), Web [#180](https://github.com/WrapLink/web/pull/180), [#184](https://github.com/WrapLink/web/pull/184), Platform [#88](https://github.com/WrapLink/platform/pull/88), [#90](https://github.com/WrapLink/platform/pull/90).

Backend main also contains [#162](https://github.com/WrapLink/backend/pull/162) (edge affinity, migration 149), and Edge Agent [#88](https://github.com/WrapLink/edge-agent/pull/88) is merged. DNS Control [#72](https://github.com/WrapLink/dns-control/pull/72), Web [#183](https://github.com/WrapLink/web/pull/183) and Platform [#91](https://github.com/WrapLink/platform/pull/91) also merged. Source merge is not a fleet rollout: keep affinity off, preserve allocation and Gaming DNS strategy, and do not assume an enabled mixed-version fleet is compatible. See [edge release](edge-release.md) for the separate approval gates.

Backend [#163](https://github.com/WrapLink/backend/pull/163) was merged after separate owner approval. It locks the pending subscription before checking outstanding crypto invoices and card receipts, refuses cancellation while an invoice can still settle, and adds tests for pending/disputed/expired and repeated cancellation, partial/full refunds and refund audit events. [PR CI 51973063025](https://github.com/WrapLink/backend/actions/runs/51973063025) passed against the then-current main, including the combined PostgreSQL 17 migration rehearsal through 149 and mocked crypto checkout. All 207 migration SQL files and the checksum manifest are byte-identical across the merge by Git blob identity; the target at that merge was 149. Refresh application/staging tests before activation; no provider qualification or production deployment is authorized.

Post-merge Backend main CI [52119846534](https://github.com/WrapLink/backend/actions/runs/52119846534) passed: disposable PostgreSQL 17 migration through 149, legacy finance upgrade/rollback/replay/refund race, legacy checkout/concurrent manual review, financial records, Go tests/vet and the mocked crypto checkout (including #163 cancellation/refund audit cases). The prior Web run covered 209 Chromium/WebKit tests, including finance/crypto specs and Persian reconciliation. Platform verified disabled crypto Compose defaults, finance preflight failure cases, DoT/Proxy overlays and shared-quota/lifecycle integration. DNS Control Go/race/vet, Edge Agent forwarding/quotas/lifecycle and Edge Proxy race/build/overlay checks passed independently. These do not verify the installed fleet or retained production data. Synthetic migration and application recovery checks passed locally. Production-derived tests and exact production images remain outstanding.

## 2. Migration inventory

The earlier [December 22 production guide](WrapLink-production-2026-12-22.md) targets schema 138; this is not an actual measurement of the running DB. Factory reset (139) may already be deployed. Compared to the documented Backend revision, all 185 historical SQL file Git blobs are unchanged. The earlier finance/affinity target added 22 SQL files for 139–149. All 207
historical SQL files are unchanged by Git blob identity since the #163 merge.
The current 150 target adds exactly two files for session-only proxy
authorization; the updated release manifest covers all 209 SQL files. Run the complete manifest check on the candidate checkout.

| Migration | Purpose / dependency | Synthetic CI up duration |
|---|---|---:|
| 139 | Factory reset audit; must precede finance | 164 ms |
| 140 | Currency catalog, prices, rates, settings and immutable audit; finance switches off | 182 ms |
| 141 | Tax/fee rules, depends on 140 | 180 ms |
| 142 | Financial attempt, capture, refund, report | 82 ms |
| 143 | Expands permission constraints, validates retained grants | 82 ms |
| 144 | Checkout quotes, submissions and card capture; depends on 140–143 | 83 ms |
| 145 | Settlement, refund audit and paid-order/payment protection | 84 ms |
| 146 | Reserved transfers, receipt guards and unique normalized refund/settlement references; depends on quotes, attempts and settlement | 84 ms |
| 147 | User preference FK to users and financial_currency | 85 ms |
| 148 | Crypto invoice, transfer, delivery replay/audit and financial refund/card guards; depends on 140–147 and existing users/subscriptions/discounts/payments; method and policy default off | 92 ms |
| 149 | Disabled edge settings, bindings, audit, entitlement cleanup and heartbeat tracking | 94 ms |
| 150 | Session-only proxy credentials, node binding, authorization views and fresh node registration | Not measured on production-derived data |

These timings are from the earlier Backend main CI run [51972966536](https://github.com/WrapLink/backend/actions/runs/51972966536) before #163 (which did not change SQL), not production estimates; lock contention, volume, existing data and I/O can differ. 139 and 149 have no explicit transaction wrapper in their up files; inspect DB state after any failure. 143 may reject incompatible existing permission codes; 146 may reject duplicate reference data on installations with draft finance populated. 148 explicitly disables the legacy crypto method. Require it already disabled and no unsettled crypto history. Many down scripts reject populated financial records; 149 down removes affinity audit/state. Never run down/force/rename or delete history in production.

Exact pending set depends on actual clean schema: 138 → 139–150;
139 → 140–150; 147 → 148–150; 148 → 149–150; 149 → 150; 150 → none.
Production was observed at 150. Migration 150 revokes active legacy proxy
credentials and sets proxy-capable nodes offline until fresh registration;
its down migration does not restore those identities. A different production
baseline below 150 needs a separately reviewed coordinated proxy rollout, not
the generic commands below. Coordinate actual Backend, Web, DNS Control,
Edge Agent and Edge Proxy revisions and test the session lifecycle. If earlier than 138, inventory all pending files and separately review earlier network/accounting migrations before extending this rehearsal. The golang-migrate ledger is current version/dirty, not a cryptographic history. Check deployed migration artifacts and actual schema. Stop if an earlier draft used 139 for finance or advanced to 149 without finance.

## 3. Configuration and dependencies

Compared with the pre-finance main baseline, base Compose adds the explicit false crypto runtime flag and clears inline/file-path gateway secrets. No new provider credentials or Web settings are needed for disabled finance. Preserve existing secrets, payment cards, ISP settings, and bank units. The wallet flow uses whole IRR; never infer Toman conversion from labels.

| Setting | Required for this release |
|---|---|
| WRAPLINK_CRYPTO_ENABLED | false (base compose.yml forces false regardless of .env) |
| BTCPAY_URL, BTCPAY_STORE | blank/unset |
| TRON_RPC_URL, TRON_RECEIVING_ADDRESSES | blank/unset |
| BTCPAY_API_FILE, BTCPAY_WEBHOOK_FILE | blank/unset, no secret mounts |
| BTCPAY_API_KEY, BTCPAY_WEBHOOK_SECRET | never supply inline; base Compose clears both |
| compose.crypto.yml | **Do not include**; optional overlay needs HTTPS BTCPay, independent TRON RPC, allowlist and two protected secret-file mounts |
| financial_settings.multicurrency, tax_enabled, fees_enabled | all false |
| payment_method_settings crypto row, crypto_settings.policy.Enabled | false, false |
| network_domain_policy_revision.edge_settings.enabled | false |
| FINANCE_TEST_DATABASE_URL, FINANCE_HTTP_TEST_DATABASE_URL, CRYPTO_TEST_DATABASE_URL, TEST_DATABASE_URL | isolated test database only, never production |

No external exchange rate, payment provider or worker is required while disabled. BTCPay/Greenfield, its community USDt plugin and independent TRON RPC are future dependencies only; review actual provider/plugin versions, chain receipts, merchant/address validation, custody and compliance separately ([crypto-payments.md](crypto-payments.md)). No real credentials, wallet addresses, provider probes, webhook registrations or money transfers for this exercise.

Platform uses postgres:17-alpine and migrate/migrate:v4.18.3. Preserve the actual production PostgreSQL major, database volume, project and overlays (DoT, mail, custom); do not upgrade database/engine incidentally. Backend is built from its independent checkout using docker/go.Dockerfile (Go 1.26) and Web uses its own Dockerfile (Node 22). Actual image IDs, registry digests if available and archive hashes are required; do not record a Git SHA as an image digest. Platform migrate mounts services/backend/migrations. Avoid blanket deploy.sh prod or checkout.sh on a live fleet.

## 4. Authorized operator inventory and secure backup (read-only against production)

Run only on the existing central host and in the actual Platform checkout. Confirm load and retention with the database owner. Use the existing Docker daemon/project; do not switch contexts unintentionally. The commands below capture metadata, image/config recovery material, and a transactionally consistent PostgreSQL custom-format backup. They do not stop services, migrate, or write database records. Use a private encrypted filesystem outside all Git/build contexts, root/operator-only, and a second encrypted off-host copy. Never paste secrets, archive contents, financial row fingerprints or logs in chat. Preserve custom roles/ACLs, tablespaces and cluster globals separately via an approved pg_dumpall/global backup (passwords only in your authorized secrets store); a logical dump does not provide WAL/PITR.

~~~bash
set -Eeuo pipefail
set +x
umask 077
cd /opt/wraplink/platform  # if different, use your existing Platform root
ROOT=$PWD
test -s .env && test -f compose.yml
docker context show
docker compose ls
docker ps --format 'table {{.Names}}\t{{.Label "com.docker.compose.project"}}\t{{.Label "com.docker.compose.service"}}'
read -rp 'Existing central Compose project name: ' PROJECT
read -rp 'Absolute encrypted backup parent: ' PARENT
PARENT=$(realpath "$PARENT")
[[ "$PARENT/" != "$ROOT/"* && -d "$PARENT" && -w "$PARENT" ]]
SAVE=$(mktemp -d "$PARENT/wraplink-finance-XXXXXXXX")
printf '%s\n' "$PROJECT" > "$SAVE/project"
backend_id=$(docker ps -q --filter "label=com.docker.compose.project=$PROJECT" --filter label=com.docker.compose.service=backend)
[[ -n "$backend_id" && "$backend_id" != *$'\n'* ]]
[[ $(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$backend_id") == "$ROOT" ]]
IFS=, read -r -a LIVE_FILES <<< "$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$backend_id")"
[[ ${#LIVE_FILES[@]} -ge 2 ]]
files=()
for f in "${LIVE_FILES[@]}"; do
  [[ -f "$f" && "${f##*/}" != compose.crypto.yml ]] || { echo 'STOP: inspect overlay configuration'; exit 1; }
  files+=(-f "$f")
done
printf '%s\n' "${LIVE_FILES[@]}" > "$SAVE/compose-files"
dc() { docker compose --project-directory "$ROOT" --env-file "$ROOT/.env" -p "$PROJECT" "${files[@]}" "$@"; }
dc config --quiet
db() { dc exec -T postgres sh -ec 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" "$@"' sh "$@"; }
db -c 'SHOW server_version; SELECT version,dirty FROM schema_migrations;' | tee "$SAVE/schema.txt"
db -Atc 'SELECT version||chr(124)||dirty::text FROM schema_migrations' > "$SAVE/schema-version"
for r in platform backend web dns-control edge-agent edge-proxy; do
  d="services/$r"; [[ "$r" != platform ]] || d=.
  [[ ! -e "$d/.git" ]] || git -C "$d" rev-parse HEAD > "$SAVE/$r.previous-revision"
done
for s in postgres backend web; do
  cid=$(dc ps -q "$s")
  [[ -n "$cid" && "$cid" != *$'\n'* ]]
  docker inspect -f '{{.Image}}' "$cid" > "$SAVE/$s.previous-image"
  docker image inspect "$(cat "$SAVE/$s.previous-image")" --format '{{.Id}} {{json .RepoDigests}}' >> "$SAVE/previous-images.txt"
  docker inspect -f '{{range .Mounts}}{{println .Type .Source .Destination .RW}}{{end}}' "$cid" | sort > "$SAVE/$s.mounts"
  tag="wraplink-recovery/$s:$(basename "$SAVE")"
  docker image tag "$(cat "$SAVE/$s.previous-image")" "$tag"
  printf '%s\n' "$tag" > "$SAVE/$s.recovery-tag"
  docker image save -o "$SAVE/$s.previous.tar" "$tag"
done
# Sensitive config archive. Separately escrow any external secrets, TLS and custom files.
tar -czf "$SAVE/private-config.tgz" .env config
sha256sum .env > "$SAVE/env.sha256"
for i in "${!LIVE_FILES[@]}"; do cp -p -- "${LIVE_FILES[$i]}" "$SAVE/compose-$i.yml"; done
df -h "$SAVE"
dc exec -T postgres sh -ec 'export PGPASSWORD="$POSTGRES_PASSWORD"; exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$SAVE/postgres.dump.partial"
test -s "$SAVE/postgres.dump.partial"
dc exec -T postgres pg_restore --list < "$SAVE/postgres.dump.partial" > "$SAVE/postgres.toc"
mv "$SAVE/postgres.dump.partial" "$SAVE/postgres.dump"
(cd "$SAVE" && sha256sum postgres.dump private-config.tgz *.previous.tar compose-*.yml > SHA256SUMS && sha256sum -c SHA256SUMS)
printf 'Privately retain backup: %s\n' "$SAVE"
~~~

Share only version/dirty status, PostgreSQL major, redacted image IDs and evidence. Copy vetted old image archives to the isolated lab over approved encrypted transport; **never copy production .env, TLS keys or real customer records into CI/chat**. Separately back up named volumes, TLS, external state and coherent DNS/edge/proxy journals per [backup-restore.md](backup-restore.md). Existing scripts assume fixed volume names and source .env as shell; the commands here intentionally avoid that. Existing restore.sh is destructive and pg_restore --clean may leave objects created after the dump. It is not a safe schema rollback: restore to a fresh DB.

A qualified data owner must sanitize a copy in an authorized disconnected environment. Preserve consistent referential identities and amount/currency/status/order/receipt/refund relationships, audit/constraints and realistic sizes; redact emails, IPs, telephone/address/name, credentials/password hashes, OAuth/refresh/API tokens, receipt images/documents, bank data, wallet addresses, logs and secrets. Remove outbound integrations. Verify no real user login is possible; use new lab credentials. Review sanitization and export an authorized sanitized PostgreSQL 17 custom-format dump and SHA-256. Keep both archives restricted. Compare migration effects to the sanitized baseline, not raw production or a synthetic fixture.

## 5. Isolated database rehearsal

Use a dedicated non-production Docker host, no shared daemon, no production mounts, no route or credentials to production. Use reviewed main containing the schema-150 toolkit and Backend's matching 209-file manifest for production-derived testing. See the linked rehearsal toolkit for the automated application checks. Run from the Platform lab checkout.

~~~bash
set -Eeuo pipefail
umask 077
git clone --branch main https://github.com/WrapLink/platform.git platform-lab
cd platform-lab
mkdir -p services
git clone --branch main https://github.com/WrapLink/backend.git services/backend
git clone --branch main https://github.com/WrapLink/web.git services/web
git rev-parse HEAD
git -C services/backend rev-parse HEAD
git -C services/web rev-parse HEAD
bash scripts/check-financial-release.sh services/backend
read -rp 'Actual clean production schema version: ' VERSION
[[ "$VERSION" =~ ^[0-9]+$ && "$VERSION" -ge 138 && "$VERSION" -le 150 ]]
for f in services/backend/migrations/*.up.sql; do
  n=${f##*/}; n=${n%%_*}
  if (( 10#$n > VERSION )); then printf '%s\n' "$f"; fi
done
read -rp 'Sanitized, authorized custom dump (absolute path): ' DUMP
read -rp 'Authorized SHA-256 of sanitized dump: ' HASH
read -rp 'New private evidence directory (must not exist): ' EVIDENCE
# Prefer the exact operator PostgreSQL image loaded from its vetted archive.
# docker image load -i /secure/operator-archive/postgres.previous.tar
# export WRAPLINK_LAB_POSTGRES_IMAGE=<actual-loaded-image-ID-or-registry-digest>
# export WRAPLINK_LAB_MIGRATE_IMAGE=<reviewed-image-ID-or-registry-digest>
REHEARSAL="$PWD/scripts/rehearse-financial-database.sh"
test -f "$REHEARSAL"
WRAPLINK_DISCARD_LAB=YES WRAPLINK_ISOLATED_LAB=YES WRAPLINK_SANITIZED_DUMP_APPROVED=YES \
  bash "$REHEARSAL" "$PWD/services/backend" "$DUMP" "$HASH" "$EVIDENCE"
~~~

The script verifies archive hash, PostgreSQL 17, clean version (138–150), dependency objects and disabled legacy crypto method; refuses a running standard production Compose project on the chosen daemon; creates a uniquely named internal Docker network, fresh PostgreSQL and no published ports. It captures row counts and SHA-256 of ordered canonical representations of **all original public tables** except schema_migrations, projecting only original columns (149 and 150 add columns), plus aggregate finance inventory. It applies each pending migration using the standard migrate image with timing, rehearses 144 down/up only if reached from pre-144, requires no historical data changes, all constraints validated/indexes ready, disabled feature flags and clean schema 150. Pre-150 sanitized input must not contain proxy credentials or proxy-capable node health rows; those operational rows are deliberately excluded by the projection, and no comparison is waived. It restores old and upgraded dumps into separate fresh DBs and compares the appropriate fingerprints. It removes only its own container/volume/network and does not start application services. Earlier or dirty schema, invalid objects, mismatch, any data difference or error is a stop condition. Never bypass guards or force migration state.

Accept only result.txt PASS, matching original/restored fingerprints, empty legacy-rows.diff, financial-inventory.diff, rollback.diff, upgraded-restore.diff and 144-replay.diff where applicable, valid constraints/indexes, dump hashes, database image IDs and actual timing. Manually compare source statements and expected original amounts in a protected environment. Review sequence values, schema/roles/ACLs and custom constraints separately; the script restores with --no-owner --no-acl into the lab role. A logical restore is not PITR. These checks prove the database-only rehearsal, not app rollback or the deployed fleet. Use the linked toolkit for automatic app checks. Preload both lab images before disconnecting.

## 6. Application rehearsal and exact image evidence

Use candidate main builds on the dedicated lab, matching production architecture and Web build args (public values only). Restore the upgraded archive into a separate app-test DB. Do not use the evidence DB for tests because application startup can seed missing default plans and perform idempotent DDL, and background workers may alter operational state. Explain any intentional changes separately. Load the previously running app images from section 4 (check IDs and archive hashes) for rollback. Backend is a scratch image; use the Web Node runtime for internal HTTP probes. Keep egress isolated and no test/provider funds or actual SMTP.

~~~bash
# In platform-lab, NOT production; keep DUMP and EVIDENCE from §5.
set -Eeuo pipefail
set +x
umask 077
grep -q '^Database PASS' "$EVIDENCE/result.txt"
test "$(git -C services/backend rev-parse HEAD)" = "$(cat "$EVIDENCE/backend.revision")"
test -z "$(docker ps -q --filter label=com.docker.compose.project=wraplink)"
LAB="wl-app-lab-$(openssl rand -hex 6)"
ART=$(mktemp -d "$(dirname "$EVIDENCE")/app-evidence-XXXXXXXX")
for r in platform backend web; do
  d=services/$r; [[ "$r" != platform ]] || d=.
  test "$(git -C "$d" branch --show-current)" = main
  git -C "$d" diff --quiet HEAD
  git -C "$d" rev-parse HEAD > "$ART/$r.revision"
done
docker build --label "org.opencontainers.image.revision=$(cat "$ART/backend.revision")" \
  -t "$LAB/backend:main" -f docker/go.Dockerfile services/backend
docker build --label "org.opencontainers.image.revision=$(cat "$ART/web.revision")" \
  --build-arg NEXT_PUBLIC_API_BASE_URL= \
  -t "$LAB/web:main" -f services/web/Dockerfile services/web
# If using Turnstile/office-map settings, repeat with the actual approved PUBLIC
# NEXT_PUBLIC_* build args; test these final images before approval.
for s in backend web; do
  docker image inspect "$LAB/$s:main" --format '{{.Id}} {{json .RepoDigests}}' > "$ART/$s.image-info"
  docker image inspect "$LAB/$s:main" --format '{{.Id}}' > "$ART/$s.image-id"
  docker image save -o "$ART/$s.tested.tar" "$LAB/$s:main"
  printf '%s\n' "$LAB/$s:main" > "$ART/$s.tag"
done
(cd "$ART" && sha256sum *.tested.tar > images.sha256 && sha256sum -c images.sha256)
PG_IMAGE=$(awk 'NR==1 {print $1}' "$EVIDENCE/database-images.txt")
docker image inspect "$PG_IMAGE" >/dev/null
docker network create --internal "$LAB"
PW=$(openssl rand -hex 32)
printf 'POSTGRES_USER=wraplink_rehearsal\nPOSTGRES_PASSWORD=%s\nPOSTGRES_DB=appdb\n' "$PW" > "$ART/lab-pg.env"
docker run -d --pull never --name "$LAB-db" --network "$LAB" --network-alias postgres \
  --env-file "$ART/lab-pg.env" "$PG_IMAGE"
for i in $(seq 1 90); do
  docker exec "$LAB-db" pg_isready -h 127.0.0.1 -U wraplink_rehearsal -d appdb >/dev/null 2>&1 && break
  sleep 1
done
docker exec "$LAB-db" pg_isready -h 127.0.0.1 -U wraplink_rehearsal -d appdb
(cd "$EVIDENCE" && sha256sum -c archives.sha256)
docker exec -i "$LAB-db" pg_restore --exit-on-error --single-transaction --no-owner --no-acl \
  -U wraplink_rehearsal -d appdb < "$EVIDENCE/upgraded.dump"
cat > "$ART/lab-backend.env" <<EOF
APP_ENV=production
FRONTEND_URL=https://web.example.invalid
DATABASE_URL=postgres://wraplink_rehearsal:$PW@postgres:5432/appdb?sslmode=disable
JWT_SECRET=$(openssl rand -hex 48)
SECURE_COOKIES=true
COOKIE_DOMAIN=
PAYMENTS_DEV_SETTLEMENT_KEY=
NETWORK_USAGE_INGEST_KEY=$(openssl rand -hex 32)
NETWORK_CONTROL_SYNC_KEY=$(openssl rand -hex 32)
DNS_CONTROL_API_URL=
DNS_CONTROL_API_TOKEN=
SMTP_HOST=mail
SMTP_PORT=25
SMTP_FROM=no-reply@example.invalid
SMTP_ALLOW_PLAINTEXT_INTERNAL=true
WRAPLINK_EMAIL_NOTIFICATIONS_ENABLED=false
WRAPLINK_PROXY_ENABLED=false
WRAPLINK_SHARED_ALLOCATIONS_ENABLED=false
WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA=false
WRAPLINK_NETWORK_SESSIONS_ENABLED=false
WRAPLINK_CRYPTO_ENABLED=false
BTCPAY_API_KEY=
BTCPAY_WEBHOOK_SECRET=
GOOGLE_OAUTH_CLIENT_ID=
GOOGLE_OAUTH_CLIENT_SECRET=
GOOGLE_OAUTH_REDIRECT_URI=
EOF
run_backend() {
  docker run -d --pull never --name "$LAB-backend" --network "$LAB" --network-alias backend \
    --env-file "$ART/lab-backend.env" \
    --mount "type=bind,src=$PWD/config/backend.yml,dst=/etc/wraplink/backend.yml,readonly" \
    "$1" -config /etc/wraplink/backend.yml
}
run_web() {
  docker run -d --pull never --name "$LAB-web" --network "$LAB" --network-alias web \
    -e NODE_ENV=production -e BACKEND_INTERNAL_URL=http://backend:7080 -e NEXT_PUBLIC_API_BASE_URL= "$1"
}
run_backend "$(cat "$ART/backend.image-id")"
run_web "$(cat "$ART/web.image-id")"
probe() {
  docker exec "$LAB-web" node -e 'fetch(process.argv[1],{signal:AbortSignal.timeout(5000)}).then(r=>{console.log(r.status);if(!r.ok)process.exit(1)}).catch(()=>process.exit(1))' "$1"
}
for i in $(seq 1 60); do probe http://backend:7080/health/live && break; sleep 2; done
probe http://backend:7080/health/live
probe http://backend:7080/api/v1/plans
probe http://backend:7080/api/v1/payment-methods
probe http://127.0.0.1:3000/en
docker exec -i "$LAB-db" psql -X -v ON_ERROR_STOP=1 -U wraplink_rehearsal -d appdb \
  < scripts/financial-preflight.sql > "$ART/app-preflight.txt"
~~~

No ports published. For browser use a private TLS test ingress/browser inside the isolated environment (secure cookies required), new test users/admin and mail capture stub with no forwarding. Do not attach to an external network. If startup fails, investigate isolated config; do not loosen production security. Required authenticated test checklist:

- Existing sanitized active/disabled users, subscriptions/status/duration/quota, orders, receipts, discounts (fixed and percentage/redemptions), wallets/ledger/payments and legacy payment methods. Verify historical amount/currency/status/identity remain unchanged; compare user and admin views and past payment statements.
- Legacy USD/IRR, Rial/Toman display, renewals, concurrent manual review/refunds, duplicate submissions, precise totals, RBAC, guest/account currency, bilingual/light/dark mobile UI. Only sample receipts and simulated settlements; no real funds. Keep tax/fees/multi-currency and crypto disabled.
- Network integration in a separate isolated simulated fleet using test tokens: matching installed node/client versions, entitlement/policy sync, managed/normal DNS and Selective Gaming A/AAAA, Developer, Full Route TCP/UDP, Proxy HTTP/SOCKS and IP auth, quotas/settlement/journals, disconnect. No production endpoints or real nodes. Keep affinity off, retain shared-allocation strategy. See [bandwidth-accounting.md](bandwidth-accounting.md), [edge-proxy.md](edge-proxy.md), [gaming-dns-rollout.md](gaming-dns-rollout.md). Individual CI passes are not sufficient evidence of compatibility with actual deployed versions.

Test application rollback against both a fresh upgraded copy and a fresh original copy using the exact previous binaries:

~~~bash
# Still on isolated lab. Load verified old archives from §4 first.
read -rp 'Verified previous Backend image ID: ' OLD_BACKEND
read -rp 'Verified previous Web image ID: ' OLD_WEB
docker image inspect "$OLD_BACKEND" "$OLD_WEB" >/dev/null
docker rm -f "$LAB-web" "$LAB-backend"
for dbname in rollback_upgraded rollback_original; do
  docker exec "$LAB-db" createdb -U wraplink_rehearsal -T template0 "$dbname"
  archive="$EVIDENCE/upgraded.dump"; [[ "$dbname" != rollback_original ]] || archive="$DUMP"
  docker exec -i "$LAB-db" pg_restore --exit-on-error --single-transaction --no-owner --no-acl \
    -U wraplink_rehearsal -d "$dbname" < "$archive"
  sed -i "s|@postgres:5432/[a-z_]*?sslmode=disable|@postgres:5432/$dbname?sslmode=disable|" "$ART/lab-backend.env"
  run_backend "$OLD_BACKEND"
  run_web "$OLD_WEB"
  for i in $(seq 1 60); do probe http://backend:7080/health/live && break; sleep 2; done
  probe http://backend:7080/health/live
  probe http://backend:7080/api/v1/plans
  probe http://127.0.0.1:3000/en
  # Pause here for the authenticated legacy tests and private evidence before removal.
  read -rp 'Type PASS only after verified legacy flow and retained data checks: ' result
  [[ "$result" == PASS ]]
  docker rm -f "$LAB-web" "$LAB-backend"
done
# Once evidence is complete, remove precisely these lab resources.
docker rm -fv "$LAB-db"
docker network rm "$LAB"
rm -f "$ART/lab-pg.env" "$ART/lab-backend.env"
unset PW
~~~

Use the same sanitized lab settings adapted to old image requirements; no production secrets. If old app fails against schema 150, application-only rollback is unverified. Do not proceed without a reviewed forward repair/recovery plan. Record exact tested revisions, effective flags, image IDs, registry digests (if present), image archive hashes and restore/migration durations. Locally built images may have empty RepoDigests; image ID and archive hash identify the actual tested image. The commands are prepared, not executed.

## 7. Production upgrade commands — NOT AUTHORIZED

**Do not run below without explicit later approval.** Require all gates in §§4–6, observed production schema, clean ledger, validated candidate and previous images, actual fleet compatibility, finance/network owner approval, backups/PITR, and a maintenance window. Stock Compose only; adapt and rehearse custom topology first. Keep existing PostgreSQL and all service identities, quota flags, TLS, credentials, volumes, project/mounts, existing DNS strategy and overlays. Do not recreate DNS/agent/proxy/mail/nginx/PostgreSQL incidentally.

Review all running node identities/revisions, health and pending holds. Drain the network pool and settle usage before freezing all application, scheduled, external and administrative writers; maintain ingress restriction through the approved maintenance mechanism. No automatic firewall commands; no blanket compose down/volume cleanup, no full deploy.sh prod, no factory reset. Use the authorized section 4 shell/functions and verify the same project/file order. If reconnected, re-establish them from the private saved paths. Review mounted changes before fast-forwarding.

~~~bash
read -rp 'Path to approved private lab app evidence: ' ART
read -rp 'Path to approved private lab DB evidence: ' EVIDENCE
(cd "$ART" && sha256sum -c images.sha256)
grep -q '^Database PASS' "$EVIDENCE/result.txt"
test "$(cat "$ART/backend.revision")" = "$(cat "$EVIDENCE/backend.revision")"
for r in platform backend web; do
  d=services/$r; [[ "$r" != platform ]] || d=.
  git -C "$d" status --short
  test "$(git -C "$d" branch --show-current)" = main
  git -C "$d" diff --quiet HEAD
  remote=$(git -C "$d" remote get-url origin)
  case "${remote%.git}" in
    "https://github.com/Wraplink/$r"|"https://github.com/WrapLink/$r"|"git@github.com:Wraplink/$r"|"git@github.com:WrapLink/$r") ;;
    *) echo "STOP: verify $r origin"; exit 1 ;;
  esac
  git -C "$d" fetch origin main
  test "$(git -C "$d" rev-parse FETCH_HEAD)" = "$(cat "$ART/$r.revision")"
  git -C "$d" merge-base --is-ancestor HEAD FETCH_HEAD
  git -C "$d" diff --name-status HEAD FETCH_HEAD -- config 'compose*.yml' migrations
done
# PAUSE to confirm bind-mounted changes and untracked paths, then:
for r in platform backend web; do
  d=services/$r; [[ "$r" != platform ]] || d=.
  git -C "$d" merge --ff-only FETCH_HEAD
  git -C "$d" rev-parse HEAD > "$SAVE/$r.candidate-revision"
  cmp "$SAVE/$r.candidate-revision" "$ART/$r.revision"
done
sha256sum -c "$SAVE/env.sha256"
bash scripts/check-financial-release.sh services/backend
dc config --quiet
dc config --format json | python3 scripts/check-accounting.py
dc config --format json | python3 -c '
import json,sys
e=json.load(sys.stdin)["services"]["backend"]["environment"]
assert e.get("WRAPLINK_CRYPTO_ENABLED")=="false"
assert all(not e.get(k) for k in ("BTCPAY_API_FILE","BTCPAY_WEBHOOK_FILE","BTCPAY_API_KEY","BTCPAY_WEBHOOK_SECRET"))
print("crypto runtime disabled; gateway credentials empty")
'
# Promote the exact tested main-derived images, do not silently rebuild.
for s in backend web; do
  docker image load -i "$ART/$s.tested.tar"
  test "$(docker image inspect "$(cat "$ART/$s.tag")" -f '{{.Id}}')" = "$(cat "$ART/$s.image-id")"
done
printf 'services:\n  backend:\n    image: %s\n  web:\n    image: %s\n' \
  "$(cat "$ART/backend.tag")" "$(cat "$ART/web.tag")" > "$SAVE/candidate.yml"
dc -f "$SAVE/candidate.yml" config --quiet
test "$(docker inspect -f '{{.Image}}' "$(dc ps -q postgres)")" = "$(awk 'NR==1 {print $1}' "$EVIDENCE/database-images.txt")"
db -Atc 'SELECT version||chr(124)||dirty::text FROM schema_migrations' > "$SAVE/current-version"
cmp "$SAVE/current-version" "$EVIDENCE/schema.before"
test "$(cat "$SAVE/current-version")" = '150|false'
~~~

Any unexpected revision/image/overlay/config/mount/schema difference is a stop condition. The recorded source SHAs are evidence, not hardcoded deployment targets; main must still match the approved lab. Record updated CI if docs-only main moves. The image IDs must match the tested target architecture/build arguments. Confirm PG image parity before deployment.

**Final maintenance only after approval (observed clean schema 150, no pending migrations).** Use an exclusive operator window, freeze external writers and ensure a recovery point consistent with journals. Keep ingress drained. Take a new final backup, not the pre-existing staging archive.

~~~bash
test "$(db -Atc 'SELECT version||chr(124)||dirty::text FROM schema_migrations')" = '150|false'
db < scripts/financial-preflight.sql
dc stop web backend
db -c "SELECT application_name,state,count(*) FROM pg_stat_activity WHERE datname=current_database() AND pid<>pg_backend_pid() GROUP BY 1,2"
# Require no remaining unapproved writers; do not terminate sessions blindly.
db -Atc 'SELECT version||chr(124)||dirty::text FROM schema_migrations' > "$SAVE/final-version"
cmp "$SAVE/final-version" "$EVIDENCE/schema.before"
dc exec -T postgres sh -ec 'export PGPASSWORD="$POSTGRES_PASSWORD"; exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$SAVE/final.dump.partial"
test -s "$SAVE/final.dump.partial"
dc exec -T postgres pg_restore --list < "$SAVE/final.dump.partial" > "$SAVE/final.toc"
mv "$SAVE/final.dump.partial" "$SAVE/final.dump"
(cd "$SAVE" && sha256sum final.dump > final.sha256 && sha256sum -c final.sha256)
db < scripts/financial-inventory.sql > "$SAVE/inventory.before.csv"
# Fingerprint original public-table columns without writing raw row data to files.
# Test time and disk/CPU impact during the sanitized rehearsal before using this.
db -At -F $'\t' -c "
 SELECT c.relname,string_agg(format('%I',a.attname),',' ORDER BY a.attnum)
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 JOIN pg_attribute a ON a.attrelid=c.oid
 WHERE n.nspname='public' AND c.relkind IN ('r','p') AND c.relname<>'schema_migrations'
 AND a.attnum>0 AND NOT a.attisdropped GROUP BY c.relname ORDER BY c.relname" > "$SAVE/original.columns"
test -s "$SAVE/original.columns"
production_fingerprint() {
  local table projection count hash
  while IFS=$'\t' read -r table projection; do
    [[ $table =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ && -n $projection ]]
    count=$(db -Atc "SELECT count(*) FROM public.\"$table\"")
    hash=$(db -qAtc "SET timezone='UTC'; SET datestyle='ISO, YMD'; SET intervalstyle='iso_8601'; SET bytea_output='hex'; SELECT to_jsonb(t)::text FROM (SELECT $projection FROM public.\"$table\") t ORDER BY to_jsonb(t)::text COLLATE \"C\"" | sha256sum | awk '{print $1}')
    printf '%s\t%s\t%s\n' "$table" "$count" "$hash"
  done < "$SAVE/original.columns"
}
production_fingerprint > "$SAVE/rows.before"
test "$(db -Atc "SELECT count(*) FROM payment_method_settings WHERE method='crypto' AND enabled IS FALSE")" = 1
# No pending migrations for this exact release and observed baseline.
# Never downgrade, rerun migration 150, or use the commands for a lower baseline.
test "$(cat "$SAVE/final-version")" = '150|false'
test "$(db -Atc 'SELECT version||chr(124)||dirty::text FROM schema_migrations')" = '150|false'
printf 'No pending migrations; migration service not started.\n' > "$SAVE/migration-duration"
db < scripts/financial-inventory.sql > "$SAVE/inventory.after.csv"
diff -u "$SAVE/inventory.before.csv" "$SAVE/inventory.after.csv" > "$SAVE/inventory.diff"
production_fingerprint > "$SAVE/rows.after"
diff -u "$SAVE/rows.before" "$SAVE/rows.after" > "$SAVE/rows.diff"
db < scripts/financial-preflight.sql > "$SAVE/preflight.txt"
test "$(db -Atc "SELECT count(*) FROM network_domain_policy_revision WHERE singleton AND edge_settings->'enabled'='false'::jsonb")" = 1
test "$(db -Atc "SELECT count(*) FROM pg_constraint WHERE connamespace='public'::regnamespace AND NOT convalidated")" = 0
test "$(db -Atc "SELECT count(*) FROM pg_index WHERE indrelid IN (SELECT oid FROM pg_class WHERE relnamespace='public'::regnamespace) AND (NOT indisvalid OR NOT indisready)")" = 0
# PAUSE: review migration and financial comparisons before starting backend.
dc -f "$SAVE/candidate.yml" up -d --no-build --pull never --no-deps --force-recreate backend
backend_id=$(dc ps -q backend)
test "$(docker inspect -f '{{.Image}}' "$backend_id")" = "$(cat "$ART/backend.image-id")"
test "$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$backend_id" | grep '^WRAPLINK_CRYPTO_ENABLED=')" = WRAPLINK_CRYPTO_ENABLED=false
BACKEND_BIND=$(docker port "$backend_id" 7080/tcp)
[[ "$BACKEND_BIND" == 127.0.0.1:* && "$BACKEND_BIND" != *$'\n'* ]]
for i in $(seq 1 60); do curl -fsS --max-time 5 "http://$BACKEND_BIND/health/live" && break; sleep 2; done
curl -fsS --max-time 10 "http://$BACKEND_BIND/health/live"
curl -fsS --max-time 10 "http://$BACKEND_BIND/api/v1/plans" >/dev/null
curl -fsS --max-time 10 "http://$BACKEND_BIND/api/v1/payment-methods" >/dev/null
# For a combined rollout, verify agents then controllers per edge-release.md.
read -rp 'Fleet registration, policy and usage verified? Type VERIFIED: ' gate
test "$gate" = VERIFIED
dc -f "$SAVE/candidate.yml" up -d --no-build --pull never --no-deps --force-recreate web
web_id=$(dc ps -q web)
test "$(docker inspect -f '{{.Image}}' "$web_id")" = "$(cat "$ART/web.image-id")"
WEB_BIND=$(docker port "$web_id" 3000/tcp)
[[ "$WEB_BIND" == 127.0.0.1:* && "$WEB_BIND" != *$'\n'* ]]
for i in $(seq 1 60); do curl -fsS --max-time 5 "http://$WEB_BIND/en" >/dev/null && break; sleep 2; done
curl -fsS --max-time 15 "http://$WEB_BIND/en" >/dev/null
dc ps
~~~

If any condition fails, keep ingress closed and investigate; never blindly retry or force. Verify exact old vs new mount/flag parity, no gateway secret mounts, migration ledger, logs (private), no restart loops. If existing Nginx caches upstream addresses, check config with dc exec -T nginx nginx -t, then reload only if needed and within the approved window (dc exec -T nginx nginx -s reload). Check actual public TLS and API/Web after the deployment. Liveness alone does not prove readiness.

**Post-deployment canary:** verify designated internal users/legacy order and subscription reads, card/ISP/wallet availability and amounts without real transfers, finance switches off, crypto hidden and runtime disabled. Confirm existing controller policy revision/sync, fresh agent/proxy heartbeats (no 401), origin TLS, A/AAAA resolution and Selective Gaming/Developer/Full Route TCP/UDP, authorized HTTP/SOCKS, quota and journal reconciliation. Check held/reserved usage did not disappear, no network strategy changed and affinity stays disabled. No production financial features are to be enabled. Gradually reopen traffic only after every agreed canary passes.

## 8. Rollback and disaster recovery

Routine rollback is application-only, if the exact previous images proved compatible with schema 150 in the lab. Keep the upgraded schema and all records; disable/keep disabled new switches, keep ingress frozen. Do not run down, force, factory reset or restore the original dump over newly written data. Review previous Compose/config model from private archive and keep actual project/mounts. If old model differs, reconstruct and review it with the same working dir and bind paths rather than blindly overwriting files. Stop if not rehearsed.

~~~bash
# Separately approved rollback, same production dc helper, writers drained.
(cd "$SAVE" && sha256sum -c SHA256SUMS)
for s in web backend; do
  docker image load -i "$SAVE/$s.previous.tar"
  test "$(docker image inspect "$(cat "$SAVE/$s.recovery-tag")" -f '{{.Id}}')" = "$(cat "$SAVE/$s.previous-image")"
done
printf 'services:\n  backend:\n    image: %s\n  web:\n    image: %s\n' \
  "$(cat "$SAVE/backend.recovery-tag")" "$(cat "$SAVE/web.recovery-tag")" > "$SAVE/rollback.yml"
dc -f "$SAVE/rollback.yml" config --quiet
# Old config/flags must match the successfully tested rollback model.
dc -f "$SAVE/rollback.yml" up -d --no-build --pull never --no-deps --force-recreate web
# For a combined rollback, restore compatible controllers then agents here.
read -rp 'Session-only fleet verified? Type VERIFIED: ' gate
test "$gate" = VERIFIED
dc -f "$SAVE/rollback.yml" up -d --no-build --pull never --no-deps --force-recreate backend
test "$(docker inspect -f '{{.Image}}' "$(dc ps -q backend)")" = "$(cat "$SAVE/backend.previous-image")"
test "$(docker inspect -f '{{.Image}}' "$(dc ps -q web)")" = "$(cat "$SAVE/web.previous-image")"
db -c 'SELECT version,dirty FROM schema_migrations;'
dc ps
~~~

Repeat all health and network checks before reopening. If migration is dirty, preserve actual DB, WAL, backups and logs; no force/renumber/delete or automatic rerun. If old app cannot work against 150, prefer forward repair.

Full database restoration is separate disaster recovery requiring approval. A pre-upgrade dump could rewind new payments, receipts, subscriptions and usage. Never use restore.sh in-place for schema rollback. Restore to a fresh instance/volume using the method in §5 or PITR; verify schema, roles/ACLs, extensions, constraints, indices, row/accounting inventory and old app/readiness. Reconcile writes since backup against statements, payment and edge journal records. Only after explicit operator/data owner authorization may there be a recovered DB cutover. Keep the original isolated for recovery/forensics.

## 9. Release gates

- [x] Verify all six original PRs and #163 merged, migration inventory and SQL hashes verified.
- [x] Verify post-merge Backend main CI for #163.
- [x] Review disabled default configuration and migrations 149–150; identify open follow-up PRs.
- [ ] Measure real clean production schema/PostgreSQL version, deployed images and actual node/overlay configuration.
- [ ] Obtain approved sanitized production archive; complete real restore, migrations, inventory and recovery tests; record timings.
- [ ] Test exact app builds and rollback images against production-derived copies; verify deployed fleet compatibility and legacy workflows. Record actual image IDs/digests and archive hashes.
- [ ] Coordinate the affinity fleet rollout separately; source PRs are merged, but deployed versions and acceptance still require verification. Refresh source review/CI where main changes. Keep affinity disabled.
- [ ] Approve secure off-host recovery/PITR, maintenance window, migration serialization, rollback criteria.
- [ ] Owner explicitly approves production deployment (not granted).
- [ ] Separate crypto/provider/compliance/operational activation approval (not granted; not needed for disabled staging).

**Final: NO-GO.** Proceed only with read-only backup preparation and isolated rehearsal. Synthetic green CI is not a production restore.
