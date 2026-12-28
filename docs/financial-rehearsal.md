# Offline financial database rehearsal

**Production stays closed for release.** This workflow reads a live PostgreSQL 17
database only in step 1. All restores, data changes and application starts take
place on a separate disposable Linux host. Never run the lab on the production
daemon. Never send archives, evidence, customer data or credentials to GitHub,
CI, chat, telemetry, cloud storage or unapproved systems.

## Release inputs and configuration

The reviewed Backend manifest covers 207 SQL files through migration 149. Its
SHA-256 is `690416a51f6880d07fffb09b2da6a36439540ef8f56a6275db9d1345d2495646`.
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
At 149 affinity must contain JSON boolean false in `edge_settings.enabled`.
A missing row, missing key, null or string value fails. These checks run before
application access and again after testing the restored copies. For older
baselines the runner verifies the legacy method and the expected migration
objects. If a live setting differs, stop and obtain an independently reviewed
plan. Never change production flags to satisfy a rehearsal.

## 1. Operator on the central server

Stage reviewed Platform main (including PR #93) as a separate checkout at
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
bash "$BACKEND/scripts/check-edge-release.sh"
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

Stop on a dirty or unexpected ledger, version outside 138–149, wrong extensions,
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
at the observed clean version from the reviewed manifest through 149. Both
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
  passwords, sessions, agent data, OAuth, IP logs, outboxes and support records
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
clean 149 and disabled feature gates. Review report.json for before/after and
rollback hashes and counts. timings.tsv measures milliseconds including startup.
The forward sum excludes the disposable 144 replay. The restore measurements
exclude application startup and reconciliation. Record total wall time from
the first restore through successful application checks separately. Neither
timing is a production recovery objective. Protect the private reports and
compare per-currency totals against the source owner’s statements.

Migrations run individually, including 146 reservations, 147 preferences, 148
crypto and 149 affinity when pending. The 144 replay is disposable only.
The runner compares all original columns plus currency totals, restores both
archives into fresh databases, and checks candidate and previous application
health, English, Persian, plans and disabled crypto. Previous images run on both an independent upgraded copy and the restored original schema. SKIPPED is never app approval.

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

CI runs only synthetic fixtures via `python3 -B scripts/test-financial-rehearsal.py -v`.
Local synthetic checks exercised schema 138 through 149 and both app generations.
No production-derived backup has been validated. Synthetic results cannot clear
the production gate.
