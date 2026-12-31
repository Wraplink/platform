# Offline financial database rehearsal

**Production stays closed for release.** This workflow reads a live PostgreSQL 17
database only in step 1. All restores, data changes and application starts take
place on a separate disposable Linux host. Never run the lab on the production
daemon. Never send archives, evidence, customer data or credentials to GitHub,
CI, chat, telemetry, cloud storage or unapproved systems.

## Release inputs and configuration

The historical Backend #167 manifest covers 209 SQL files through migration 150. Its
SHA-256 is `6b64c37e00a43d52813e3c91031105be5ed9f260342d351e3e178ee9bb4a5300`.
On 2026-12-30/31 the operator reported PostgreSQL 17.12 with clean migration 150
and both crypto database gates false. There are no pending numbered migrations
at this release target. No production archive has been restored and no actual
production image digests have been checked. The earlier fixture results below
are historical, not evidence for this new target.
Recheck main before use. Stop for a newer schema or manifest until the schema,
projection and recovery policy have been reviewed and retested. This release
adds no required gateway or affinity variables for the disabled rollout.
Keep the existing Compose project and overlays, exclude compose.crypto.yml,
leave WRAPLINK_CRYPTO_ENABLED=false and leave BTCPAY_URL, BTCPAY_STORE,
BTCPAY_API_KEY, BTCPAY_WEBHOOK_SECRET, BTCPAY_API_FILE, BTCPAY_WEBHOOK_FILE,
TRON_RPC_URL and TRON_RECEIVING_ADDRESSES unset. Keep all financial switches,
both crypto database gates and the 149 edge_settings.enabled flag false.
Preserve existing DNS strategy, Gaming, Developer, Proxy and shared quota settings.
Do not reuse a production .env on the lab host.

The optional notification service creates 13 tables outside the numbered
migrations. If its outbox is present, the sanitizer reconstructs the complete
reviewed schema from Backend's `internal/emailnotifications/schema.sql`
(SHA-256 `2748ccd0afda0257d69b97bf013e7cbd05a6442448e9624ecfedc37f1075b275`).
Partial or modified schemas stop the run. No source notification rows enter the
projection. The reconstructed global switch is off and the test application
forces `WRAPLINK_EMAIL_NOTIFICATIONS_ENABLED=false`. Do not enable SMTP.

From 147 onward the sanitizer and runner require a clean reviewed version,
disabled finance switches and exactly one disabled crypto payment method.
At 148 the crypto policy must also contain JSON boolean false in `Enabled`.
At 149 and later affinity must contain JSON boolean false in `edge_settings.enabled`.
At 150 the session-only proxy binding constraint, enabled trigger, pending
index, required columns and authorization/readiness views must be present.
The sanitizer additionally compares the 150 proxy trigger/function/view
definitions with the exact pinned schema. A ledger change alone is insufficient.
A missing row, missing key, null or string value fails. These checks run before
application access and again after testing the restored copies. For older
baselines the runner verifies the legacy method and the expected migration
objects. If a live setting differs, stop and obtain an independently reviewed
plan. Never change production flags to satisfy a rehearsal.

For Backend #168 the [151 release gate](edge-release.md#route-revision-hotfix-candidate-backend-168) supersedes the historical 150 target. The runner derives its target from the pinned checkout. An input at clean 150 receives only 151 on the isolated copy. An input at 151 requires the matching 211-file manifest and skips all migrations. The disabled-feature gate still applies. An enabled source requires separate review and must never be modified to clear this check.

## 1. Operator on the central server

Stage reviewed Platform main containing the schema-150 rehearsal update (not the old 149-only toolkit), after [Backend #168](https://github.com/WrapLink/backend/pull/168) and its main CI pass as a separate checkout at
`/opt/wraplink/rehearsal-tools` and a clean, verified Backend main at
`/opt/wraplink/rehearsal-backend`. Do not switch the live checkout. Confirm the
mounted, encrypted, operator-only filesystem at `/mnt/secure` with the storage
owner. Use a new run directory. Run counts off-peak with no concurrent schema
changes. The inspection reads the running Compose project's labels, checks the
root and PostgreSQL container, uses its exact overlays, and never sources .env.
Confirm the project shown below against the running central stack.

~~~bash
set -Eeuo pipefail
set +x
umask 077
cd /opt/wraplink/platform
TOOLS=/opt/wraplink/rehearsal-tools
BACKEND=/opt/wraplink/rehearsal-backend
docker compose ls
read -rp 'Central project name: ' PROJECT
git -C "$TOOLS" rev-parse HEAD
git -C "$BACKEND" rev-parse HEAD
bash "$TOOLS/scripts/check-financial-release.sh" "$BACKEND"
PG_ID=$(docker ps -q --filter "label=com.docker.compose.project=$PROJECT" --filter label=com.docker.compose.service=postgres)
[[ -n $PG_ID && $PG_ID != *$'\n'* ]]
docker exec "$PG_ID" sh -ec 'df -h "$PGDATA"'
df -h /mnt/secure
bash "$TOOLS/scripts/financial-backup.sh" inspect "$PROJECT" "$BACKEND"
mountpoint -q /mnt/secure
RUN=$(mktemp -d /mnt/secure/wraplink-XXXXXXXX)
time WRAPLINK_ENCRYPTED_STORAGE=YES bash "$TOOLS/scripts/financial-backup.sh" backup "$PROJECT" "$BACKEND" "$RUN/source"
(cd "$RUN/source" && sha256sum -c raw.sha256)
printf '%s\n' "$RUN"
~~~

Stop on a dirty or unexpected ledger, version outside 138–151 or above the pinned target, wrong extensions,
unexpected migration list, or PostgreSQL major other than 17. The backup is a
consistent pg_dump custom archive. Inspection counts are a separate snapshot.
Record the digest in a separate authenticated operator record. SHA-256 detects
corruption and cannot authenticate a replaced archive plus sidecar. Keep the
original restricted under retention policy. This portable archive omits grants
and ownership. Retain separate role, configuration, volume, WAL and PITR backups
per [the recovery plan](finance-production-upgrade.md#4-authorized-operator-inventory-and-secure-backup-read-only-against-production).
Never restore a sanitized archive for production recovery.

## 2. Authorized disconnected sanitization host

Use an offline, single-tenant disposable machine with local Docker socket,
Python 3.10+, Bash, PostgreSQL 17 Alpine and migrate v4.18.3 already loaded.
Disable or encrypt swap, disable crash collection and use encrypted scratch,
including the Docker data root. Block all egress including DNS at the host.
Size RAM for raw data, a second projected copy, validation databases, temp sorts
and WAL. The sanitizer uses tmpfs capped at 70% of host RAM. Use a larger
isolated machine if needed. Verify image IDs, migration checksums, reviewed
tooling and trusted source provenance before import. A PostgreSQL archive can
execute code. Never process an untrusted dump.

Bring only the authorized archive by encrypted offline media. Mount its private
0700 directory at /mnt/secure/source with raw.dump mode 0600. Stage the same
reviewed checkouts at the paths below. Confirmation permits destruction of only
new lab resources. No URLs, live credentials, production volumes or .env files.

~~~bash
set -Eeuo pipefail
set +x
umask 077
cd /opt/wraplink/rehearsal-tools
BACKEND=/opt/wraplink/rehearsal-backend
mountpoint -q /mnt/secure
LAB=$(mktemp -d /mnt/secure/lab-XXXXXXXX)
docker image inspect postgres:17-alpine migrate/migrate:v4.18.3 --format '{{.Id}} {{json .RepoDigests}}'
read -rp 'Authenticated raw SHA-256: ' RAW_SHA
export WRAPLINK_ISOLATED_LAB=YES
time python3 scripts/financial-sanitize.py "$BACKEND" /mnt/secure/source/raw.dump "$RAW_SHA" "$LAB/projected" --confirm-discard-lab
(cd "$LAB/projected" && sha256sum -c sanitized.sha256 && cat projection.json)
printf '%s\n' "$LAB"
~~~

The raw cluster has no network or host mounts. It reconstructs a trusted schema
at the observed clean version from the reviewed manifest through the selected target. Both
schemas pass through pg_dump/restore to normalize PostgreSQL expressions. Extra,
missing or changed tables and columns, unexpected constraints and indexes, and
unreviewed migration files stop projection. Review any new schema before changing
the pinned manifest or field policy. Only named fields from selected tables cross
into the fresh schema. Replica mode is limited to individual COPY sessions in
that private database. Independent restoration validates constraints before the
archive is given its final name.

* Retain relational UUIDs, timestamps, order numbers, amounts, currencies, tax,
  discount, fee, rates, wallet ledger and settlement relationships. Numeric quote
  JSON is processed in PostgreSQL without floating point. Unknown quote fields
  fail closed. Salting is per run. Plan and discount codes and references are
  mapped consistently. Nonfinancial operational tables revert to migration seeds.
* Replace emails, names, bank and receipt data, login state, gateway references,
  addresses and policy. Strip payment metadata and audit detail. Credentials,
  passwords, sessions, proxy bindings/IP approvals/tickets, agent data, OAuth, IP logs, outboxes and support records
  are excluded. Salt and source DDL are never exported. This is pseudonymized,
  still sensitive data. Retained IDs, timestamps and amounts can enable linkage.
* Inspect projection counts and approve residual risk inside quarantine. Only a
  reviewed sanitized archive and its independently recorded hash may enter a
  separate offline test lab. Keep application and config images free of secrets.
  Never use the raw file for the next step.

## 3. Restore, migrate and test rollback

Use the same directory variables on an approved offline test host. Load reviewed
candidate main and previous production image archives first. See
[image preparation](finance-production-upgrade.md#6-application-rehearsal-and-exact-image-evidence)
for build options and extended authenticated checks. Supply local image IDs.
No SMTP, agent, live payment, webhook or crypto credentials are required.
The runner uses an internal network without published ports. Keep the host
disconnected. The application test runs read-only images with development
settings and temporary lab credentials. It performs GET requests only.

~~~bash
set -Eeuo pipefail
set +x
umask 077
cd /opt/wraplink/rehearsal-tools
BACKEND=/opt/wraplink/rehearsal-backend
read -rp 'Absolute approved lab directory containing projected/: ' LAB
[[ $LAB == /* && -f "$LAB/projected/sanitized.dump" && ! -e "$LAB/evidence" ]]
df -h "$LAB" "$(docker info --format '{{.DockerRootDir}}')"
free -h
read -rp 'Approved sanitized SHA-256: ' APPROVED
read -rp 'Candidate Backend image ID: ' CANDIDATE_BACKEND
read -rp 'Candidate Web image ID: ' CANDIDATE_WEB
read -rp 'Previous Backend image ID: ' PREVIOUS_BACKEND
read -rp 'Previous Web image ID: ' PREVIOUS_WEB
export CANDIDATE_BACKEND CANDIDATE_WEB PREVIOUS_BACKEND PREVIOUS_WEB
export WRAPLINK_ISOLATED_LAB=YES WRAPLINK_DISCARD_LAB=YES
export WRAPLINK_SANITIZED_DUMP_APPROVED=YES WRAPLINK_APP_TEST=YES
time bash scripts/rehearse-financial-database.sh "$BACKEND" "$LAB/projected/sanitized.dump" "$APPROVED" "$LAB/evidence"
(
  cd "$LAB/evidence"
  sha256sum -c archives.sha256
  grep -Fx 'Database PASS. Application smoke and rollback PASS.' result.txt
  cmp before.csv after.csv
  cmp before.rows after.rows
  cmp before.rows rollback.rows
  cmp upgraded.rows upgraded-restored.rows
  for f in *.diff; do test -f "$f" && test ! -s "$f"; done
  awk '$1 ~ /^up-[0-9]+$/ {ms+=$2} $1 ~ /restore/ {print $1,$2,"ms"} END {print "forward migrations",ms+0,"ms"}' timings.tsv
  cat result.txt report.md
)
~~~

Require successful exit, both PASS results, empty diffs, verified images,
a clean target ledger and disabled feature gates. A baseline at 150 must show only 151 for Backend #168, or zero forward migrations for #167 (see migration-plan.txt). Review report.json for before/after and
rollback hashes and counts. timings.tsv measures milliseconds including startup.
The forward sum excludes the disposable 144 replay. The restore measurements
exclude application startup and reconciliation. Record total wall time from
the first restore through successful application checks separately. Neither
timing is a production recovery objective. Protect the private reports and
compare per-currency totals against the source owner’s statements.

Migrations run individually, including 146 reservations, 147 preferences, 148
crypto, 149 affinity and 150 session-only proxy when pending. The 144 replay
is disposable only. Migration 150 intentionally revokes legacy proxy
credentials and marks proxy nodes offline; these operational rows are excluded
from the reviewed projection. The runner refuses pre-150 archives with proxy
credentials or proxy-capable node health rows instead of ignoring their changes.
All original table comparisons remain strict. Never run the 150 down migration:
it does not recover revoked identities, and older applications must be tested
against the actual upgraded schema. See [proxy roll-out](proxy.md) for fleet
compatibility. A source matching the pinned target is restored and compared without migrations.
The runner compares all original columns plus currency totals, restores both
archives into fresh databases, and checks candidate and previous application
health, English, Persian, plans and disabled crypto. Previous images run on both an independent upgraded copy and the restored original schema. SKIPPED is never app approval.

## Synthetic verification on 2026-12-28

The networkless VM used three vCPUs, 8 GiB RAM and a 22 GiB virtual disk.
These are fixture resources. Size the production-derived lab from measured
database size, available RAM, temporary sort space and WAL growth.

* Backend `76508291c7d3e088645ab4bba2a8f52d89a10033`, Platform base
  `a2f1093801c6e4c10679de91606b02e4730333ce`, DNS Control
  `dc4deba34bbab2a9a513a312dd765b22ceac1b2c`. All 207 reviewed SQL files
  matched. No version above 149 was present.
* The 138–150 fixture run used Web `632ab393baa8982c8e4f0944a1d32c123f383026`.
  Forward migrations totaled 6.870 seconds, excluding 144 down/replay.
  Initial, rollback and upgraded restores took 1.374, 1.351 and 1.860 seconds.
  Nine comparisons were empty. The USD and IRR totals, discount redemption,
  receipt, pending subscriptions and maximum signed bigint wallet survived.
* After Web changed to `0e0791fba3fe2f0f4e47d9ccf044a775aadac835`, its rebuilt
  image passed the schema 149 app probes. The previous pair also passed.
  [Web CI](https://github.com/Wraplink/web/actions/runs/52377508556) passed
  212 browser tests including the themed confirmation dialog, mobile Persian
  RTL, checkout and receipt review on Chromium and WebKit.
* The reporting test needs Backend's optional notification schema. For a fresh
  disposable reporting fixture only, after migrating the isolated test database,
  load the pinned DDL before running the test. This does not start a mail worker.

~~~bash
cd /opt/wraplink/rehearsal-backend
test "$(sha256sum internal/emailnotifications/schema.sql | cut -c1-64)" = 2748ccd0afda0257d69b97bf013e7cbd05a6442448e9624ecfedc37f1075b275
: "${OPERATIONS_TEST_DATABASE_URL:?disposable offline reporting fixture only}"
psql -X -v ON_ERROR_STOP=1 -1 "$OPERATIONS_TEST_DATABASE_URL" -f internal/emailnotifications/schema.sql -c 'UPDATE email_notification_global SET enabled=false'
go test -count=1 -v -run '^TestOperationsDatabase$' ./internal/payments
~~~

The populated 149 fixture retained one capture, three quotes, three invoices
and two refunds totaling 838 minor units. The payment attempt total was 838,
including 75 tax and 13 customer fee. The outbox canary was absent after restore.
The simulated provider test used its own disposable database. Do not copy test
settings to an application rehearsal or a production database.

| Offline image | Local image ID (SHA-256) |
|---|---|
| Backend | `fe887f3d249b28c2f6745172e5ab2d60e6ae173f16cca8bd41fdc44ecacf3ff0` |
| Web before dialog update | `0a0b183c5473c8d3a4e2b8936b670f300b992e38072bfed9d7f27c91fdbe01d3` |
| Web after dialog update | `75d956e86b12803f8c79e45e24caebdc53c33b8a688a9a7d6e03dd77fb02733a` |
| Previous Backend fixture | `07fefdfb4728b78da0c10cb9bbcc16d094f8582a3d5d20f6c8454f26534ac24e` |
| Previous Web fixture | `cd2f00475f48d79d62751c17af9e4702f71861e30fe7737eff644c1294ef1a7a` |
| PostgreSQL 17 Alpine | `14ade0acda6af2a51c3d6710bc2b8a16f12e58eb147907ec754ae7c332cb8178` |
| migrate v4.18.3 | `f194dc3d82fe3b74e9b3fb9fbcc59df905a74269cb709caee7cac0f8dddbca74` |

These local image IDs identify synthetic builds. Capture the production image
IDs independently. Repeat recovery with those exact previous images before
approving release.

## Failure handling and production gates

Keep partial files in quarantine. Never reuse an output directory. A schema
difference requires investigation of the actual migration chain and data policy.
A checksum failure requires a new authenticated copy. For integrity or migration
failure inspect failed-step, private logs and diff files. Never force a version
or edit history. On interruption verify resource ownership before removing any
remaining disposable container or volume. Crypto-erase ephemeral storage after
retention and audit approval. Recheck provider isolation and crypto flags if
application probes fail. Never enable crypto to get a passing result.

After **separate approval**, use the [central upgrade commands](finance-production-upgrade.md#7-production-upgrade-commands--not-authorized)
and [emergency rollback](finance-production-upgrade.md#8-rollback-and-disaster-recovery).
Require old applications on the upgraded schema before application-only rollback.
A full recovery requires an independent fresh restore of the protected original
or PITR and reconciliation of later payments and usage before cutover.

The schema-150 checks use synthetic fixtures; no production restore is claimed. CI runs only synthetic fixtures via `python3 -B scripts/test-financial-rehearsal.py -v`.
Local synthetic checks exercised schema 138 through 149 and both app generations.
No production-derived backup has been validated. Synthetic results cannot clear
the production gate.
