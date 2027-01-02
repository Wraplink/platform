#!/usr/bin/env bash
# Operator-run on a dedicated NON-production Docker host. Never accepts a DB URL.
set -Eeuo pipefail
export LC_ALL=C
unset DOCKER_CONTEXT
export DOCKER_HOST=unix:///var/run/docker.sock
here=$(cd "$(dirname "$0")" && pwd)
apps=SKIPPED
step=setup
dbstatus=FAIL
umask 077
set +x
usage() {
  cat <<'EOF'
Usage: WRAPLINK_DISCARD_LAB=YES WRAPLINK_ISOLATED_LAB=YES WRAPLINK_SANITIZED_DUMP_APPROVED=YES \
  bash scripts/rehearse-financial-database.sh BACKEND_CHECKOUT SANITIZED_CUSTOM_DUMP EXPECTED_SHA256 NEW_EVIDENCE_DIR
Uses local Docker, starts a fresh PostgreSQL 17 container on an internal network
with no published ports, migrates to the pinned target (150 through 152), checks historical rows, restores
both old and upgraded dumps into new databases, and removes its containers/network.
Requires an independently reviewed sanitized backup and a main checkout. Output
is private; upgraded.dump is sanitized data and must be protected. Set WRAPLINK_APP_TEST=YES for offline application smoke tests. Never contacts a payment provider, or accepts production DB URLs.
EOF
}
[[ ${1:-} != --help ]] || { usage; exit 0; }
[[ $# == 4 && ${WRAPLINK_DISCARD_LAB:-} == YES ]] || { usage >&2; exit 2; }
[[ ${WRAPLINK_ISOLATED_LAB:-} == YES && ${WRAPLINK_SANITIZED_DUMP_APPROVED:-} == YES ]] || {
  echo 'STOP: require an explicitly authorized sanitized dump and a dedicated lab Docker host.' >&2; exit 2;
}
for cmd in docker git openssl sha256sum sort realpath diff awk date mktemp grep tail sleep; do command -v "$cmd" >/dev/null; done
backend=$(realpath "$1")
dump=$(realpath "$2")
expected=$3
[[ $expected =~ ^[0-9a-fA-F]{64}$ && -s $dump && -f $dump ]]
[[ $(sha256sum "$dump" | awk '{print $1}') == "${expected,,}" ]] || { echo 'STOP: backup hash mismatch' >&2; exit 1; }
[[ -z ${CI:-} && $(stat -c %a "$dump") == 600 && -O $dump ]]
if git -C "$(dirname "$dump")" rev-parse --git-dir >/dev/null 2>&1 ||
   git -C "$(dirname "$4")" rev-parse --git-dir >/dev/null 2>&1; then
  echo 'Keep all archives and evidence outside Git.' >&2; exit 1
fi
[[ $(git -C "$backend" branch --show-current) == main ]]
git -C "$backend" diff --quiet
git -C "$backend" diff --cached --quiet
git -C "$backend" diff --quiet HEAD -- migrations scripts
[[ -z $(git -C "$backend" ls-files --others --exclude-standard -- migrations scripts) ]]
bash "$here/check-financial-release.sh" "$backend"
[[ -s "$backend/migrations/000150_proxy_session_only.up.sql" ]]
target=150
if [[ -s "$backend/migrations/000151_route_policy_revision.up.sql" ]]; then target=151; fi
if [[ -s "$backend/migrations/000152_node_lifecycle.up.sql" ]]; then target=152; fi
# Refuse to run on a Docker daemon presently hosting the production Compose project.
[[ -z $(docker ps -q --filter label=com.docker.compose.project=wraplink) ]] || {
  echo 'STOP: a running WrapLink project exists on this Docker daemon; use a separate lab.' >&2; exit 1;
}
[[ -z $(docker ps -q --filter label=com.docker.compose.service=backend) ]]
[[ ! -e $4 && ! -L $4 ]] || { echo 'STOP: evidence directory must not exist' >&2; exit 1; }
mkdir -m 700 -- "$4"
out=$(realpath "$4")
id="wl-finance-lab-$(openssl rand -hex 8)"
net="$id-net"
pg="$id-pg"
tmp=$(mktemp -d)
net_created=false
pg_created=false
cleanup() {
  code=$?
  trap - EXIT
  if [[ $pg_created == true ]]; then docker rm -fv "$pg" >/dev/null || code=1; fi
  if [[ $net_created == true ]]; then docker network rm "$net" >/dev/null || code=1; fi
  rm -rf -- "$tmp"
  if ((code)); then printf '%s\n' "$step" > "$out/failed-step"; fi
  python3 "$here/financial-evidence.py" "$out" "$dbstatus" "$apps" || code=1
  if ((code)); then echo "FAILED: retain private evidence in $out" >&2; fi
  exit "$code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
printf '%s\n' "$(git -C "$backend" rev-parse HEAD)" > "$out/backend.revision"
printf '%s\n' "${expected,,}" > "$out/input.sha256"
docker context show > "$out/docker-context"
docker version --format '{{.Server.Version}}' > "$out/docker-version"
# Fetch only on the lab host, before creating the internal network.
pgref=${WRAPLINK_LAB_POSTGRES_IMAGE:-postgres:17-alpine}
migref=${WRAPLINK_LAB_MIGRATE_IMAGE:-migrate/migrate:v4.18.3}
pgimage=$(docker image inspect "$pgref" -f '{{.Id}}')
migimage=$(docker image inspect "$migref" -f '{{.Id}}')
printf '%s\n' "$pgref" "$migref" > "$out/database-image-refs.txt"
docker image inspect "$pgimage" "$migimage" --format '{{.Id}} {{json .RepoDigests}}' > "$out/database-images.txt"
password=$(openssl rand -hex 32)
printf 'POSTGRES_USER=wraplink_rehearsal\nPOSTGRES_PASSWORD=%s\nPOSTGRES_DB=baseline\n' "$password" > "$tmp/pg.env"
docker network create --internal "$net" >/dev/null
net_created=true
docker run -d --pull never --name "$pg" --network "$net" --network-alias postgres \
  --log-driver none --env-file "$tmp/pg.env" "$pgimage" >/dev/null
pg_created=true
[[ $(docker network inspect -f '{{.Internal}}' "$net") == true ]]
[[ -z $(docker port "$pg") ]]
for ((i=0;i<90;i++)); do
  if docker exec "$pg" pg_isready -h 127.0.0.1 -U wraplink_rehearsal -d baseline >/dev/null 2>&1; then break; fi
  sleep 1
done
docker exec "$pg" pg_isready -h 127.0.0.1 -U wraplink_rehearsal -d baseline >/dev/null
sql() {
  local db=$1
  shift
  docker exec -i "$pg" psql -X -q -A -t -v ON_ERROR_STOP=1 -U wraplink_rehearsal -d "$db" "$@"
}
restore() {
  local db=$1 archive=$2
  docker exec -i "$pg" pg_restore --exit-on-error --single-transaction --no-owner --no-acl \
    -U wraplink_rehearsal -d "$db" < "$archive"
}
backup() {
  local db=$1 archive=$2
  docker exec "$pg" pg_dump -Fc -U wraplink_rehearsal -d "$db" > "$archive"
  test -s "$archive"
}
create_db() { docker exec "$pg" createdb -U wraplink_rehearsal -T template0 "$1"; }
version() { sql "$1" -c 'SELECT version::text||chr(124)||dirty::text FROM schema_migrations'; }
# Validate custom archive and source major without emitting the TOC publicly.
docker exec -i "$pg" pg_restore --list < "$dump" > "$out/input.toc"
grep -Eq 'Dumped from database version: 17([.[:space:]]|$)' "$out/input.toc" || {
  echo 'STOP: source PostgreSQL major not verified as 17; adapt and independently rehearse version upgrade.' >&2; exit 1;
}
start=$(date +%s%3N)
step=baseline
restore baseline "$dump" > "$out/initial-restore.log" 2>&1
printf 'initial_restore\t%s\n' "$(( $(date +%s%3N)-start ))" > "$out/timings.tsv"
initial=$(version baseline)
[[ $initial =~ ^(138|139|14[0-9]|150|151|152)\|false$ ]] || {
  echo 'STOP: dirty, unknown, or out-of-scope schema version; inventory earlier migrations and review separately.' >&2; exit 1;
}
v=${initial%|false}
(( v <= target )) || { echo "Source newer than candidate" >&2; exit 1; }
printf '%s\n' "$initial" > "$out/schema.before"
# Detect draft numbering errors and missing chained schema objects. Keep all feature gates off.
for spec in '139:factory_reset_audit' '140:financial_settings' '141:financial_tax' \
            '142:financial_attempt' '144:financial_quote' '145:financial_settlement' \
            '146:financial_reservation' '147:financial_preference' '148:crypto_settings' '149:network_edge_affinity' '150:proxy_pending_node_idx'; do
  number=${spec%%:*}; object=${spec#*:}
  exists=$(sql baseline -c "SELECT to_regclass('public.$object') IS NOT NULL")
  if ((v >= number)); then [[ $exists == t ]]; else [[ $exists == f ]]; fi || {
    echo "STOP: schema/ledger mismatch at $number ($object)" >&2; exit 1;
  }
done
[[ $(sql baseline -c "SELECT count(*) FROM payment_method_settings WHERE method='crypto' AND NOT enabled") == 1 ]] || {
  echo 'STOP: legacy crypto method not disabled; reconcile before upgrading.' >&2; exit 1;
}
# Preserve ALL original public-table rows using their original column projections.
# New columns in 149 and 150 are deliberately excluded from the pre/post comparison.
# Proxy credentials and health rows must be absent in projected pre-150 inputs: the
# migration intentionally revokes credentials and marks proxy nodes offline. Do not
# waive the row comparisons for a populated operational archive.
columns() {
  sql "$1" -F $'\t' -c "
    SELECT c.relname, string_agg(format('%I',a.attname),',' ORDER BY a.attnum)
    FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    JOIN pg_attribute a ON a.attrelid=c.oid
    WHERE n.nspname='public' AND c.relkind IN ('r','p')
      AND c.relname<>'schema_migrations' AND a.attnum>0 AND NOT a.attisdropped
    GROUP BY c.relname ORDER BY c.relname"
}
fingerprint() {
  local db=$1 cols=$2 table projection
  while IFS=$'\t' read -r table projection; do
    [[ $table =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ && -n $projection ]] || return 1
    printf "SELECT '%s|'; SELECT '%s',to_jsonb(t)::text FROM (SELECT %s FROM public.\"%s\") t ORDER BY to_jsonb(t)::text COLLATE \"C\";\n" "$table" "$table" "$projection" "$table"
  done < "$cols" | sql "$db" | python3 "$here/financial-evidence.py" hash
}
integrity() {
  local db=$1 prefix=$2
  sql "$db" -c "SELECT conrelid::regclass,conname,contype,convalidated FROM pg_constraint WHERE connamespace='public'::regnamespace ORDER BY conrelid::regclass::text,conname" > "$out/$prefix.constraints"
  sql "$db" -c "SELECT indexrelid::regclass,indisvalid,indisready FROM pg_index WHERE indrelid IN (SELECT oid FROM pg_class WHERE relnamespace='public'::regnamespace) ORDER BY indexrelid::regclass::text" > "$out/$prefix.indexes"
  [[ $(sql "$db" -c "SELECT count(*) FROM pg_constraint WHERE connamespace='public'::regnamespace AND NOT convalidated") == 0 ]]
  [[ $(sql "$db" -c "SELECT count(*) FROM pg_index WHERE indrelid IN (SELECT oid FROM pg_class WHERE relnamespace='public'::regnamespace) AND (NOT indisvalid OR NOT indisready)") == 0 ]]
}
platform=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
test -s "$platform/scripts/financial-inventory.sql"
test -s "$platform/scripts/financial-preflight.sql"
if ((v >= 147)); then
  sql baseline < "$platform/scripts/financial-preflight.sql" > "$out/source-preflight.txt"
fi
if ((v < 150)); then
  [[ $(sql baseline -c 'SELECT count(*) FROM proxy_credentials') == 0 ]] || {
    echo 'STOP: pre-150 archive contains proxy credentials; require reviewed offline projection.' >&2; exit 1;
  }
  [[ $(sql baseline -c 'SELECT count(*) FROM network_agent_health WHERE proxy_capacity>0') == 0 ]] || {
    echo 'STOP: pre-150 archive contains proxy node health; require reviewed offline projection.' >&2; exit 1;
  }
fi
columns baseline > "$out/original.columns"
test -s "$out/original.columns"
fingerprint baseline "$out/original.columns" > "$out/before.rows"
integrity baseline before
sql baseline < "$platform/scripts/financial-inventory.sql" > "$out/before.csv"
# Preserve exact starting schema and data, independently prove restoration later.
backup baseline "$out/baseline-restored.dump"
migrate() {
  docker run --rm --pull never --network "$net" \
    --mount "type=bind,src=$backend/migrations,dst=/migrations,readonly" \
    "$migimage" -path /migrations \
    -database "postgres://wraplink_rehearsal:$password@postgres:5432/baseline?sslmode=disable" "$@"
}
timed_migrate() {
  local label=$1; shift
  step=$label
  local started
  started=$(date +%s%3N)
  migrate "$@" > "$out/$label.log" 2>&1
  printf '%s\t%s\n' "$label" "$(( $(date +%s%3N)-started ))" >> "$out/timings.tsv"
}
pending=()
for file in "$backend"/migrations/*.up.sql; do
  name=${file##*/}
  number=$((10#${name%%_*}))
  if ((number > v)); then pending+=("$name"); fi
done
printf 'Pending numbered migrations: %s\n' "${#pending[@]}" > "$out/migration-plan.txt"
if ((${#pending[@]})); then printf '%s\n' "${pending[@]}" >> "$out/migration-plan.txt"; fi
for file in "$backend"/migrations/*.up.sql; do
  name=${file##*/}
  number=$((10#${name%%_*}))
  (( number > v )) || continue
  timed_migrate "up-$number" up 1
  [[ $(version baseline) == "$number|false" ]]
  if ((number == 144)); then
    fingerprint baseline "$out/original.columns" > "$out/144-before-down.rows"
    timed_migrate down-144 down 1
    [[ $(version baseline) == '143|false' ]]
    timed_migrate replay-144 up 1
    [[ $(version baseline) == '144|false' ]]
    fingerprint baseline "$out/original.columns" > "$out/144-after-replay.rows"
    diff -u "$out/144-before-down.rows" "$out/144-after-replay.rows" > "$out/144-replay.diff"
  fi
done
[[ $(version baseline) == "$target|false" ]]
step=integrity
version baseline > "$out/schema.after"
sql baseline < "$platform/scripts/financial-preflight.sql" > "$out/financial-preflight.txt"
[[ $(sql baseline -c "SELECT count(*) FROM crypto_settings WHERE policy->'Enabled'='false'::jsonb") == 1 ]]
[[ $(sql baseline -c "SELECT count(*) FROM network_domain_policy_revision WHERE singleton AND edge_settings->'enabled'='false'::jsonb") == 1 ]]
fingerprint baseline "$out/original.columns" > "$out/after.rows"
diff -u "$out/before.rows" "$out/after.rows" > "$out/legacy-rows.diff"
sql baseline < "$platform/scripts/financial-inventory.sql" > "$out/after.csv"
diff -u "$out/before.csv" "$out/after.csv" > "$out/financial-inventory.diff"
integrity baseline after
columns baseline > "$out/upgraded.columns"
fingerprint baseline "$out/upgraded.columns" > "$out/upgraded.rows"
backup baseline "$out/upgraded.dump"
# Database recovery tests use entirely new databases; not an in-place --clean.
step=restore
for db in rollback_copy upgraded_copy; do create_db "$db"; done
start=$(date +%s%3N)
restore rollback_copy "$dump" > "$out/rollback-restore.log" 2>&1
printf 'rollback_restore\t%s\n' "$(( $(date +%s%3N)-start ))" >> "$out/timings.tsv"
[[ $(version rollback_copy) == "$initial" ]]
fingerprint rollback_copy "$out/original.columns" > "$out/rollback.rows"
diff -u "$out/before.rows" "$out/rollback.rows" > "$out/rollback.diff"
integrity rollback_copy rollback
diff -u "$out/before.constraints" "$out/rollback.constraints" > "$out/rollback-constraints.diff"
diff -u "$out/before.indexes" "$out/rollback.indexes" > "$out/rollback-indexes.diff"
start=$(date +%s%3N)
restore upgraded_copy "$out/upgraded.dump" > "$out/upgraded-restore.log" 2>&1
printf 'upgraded_restore\t%s\n' "$(( $(date +%s%3N)-start ))" >> "$out/timings.tsv"
[[ $(version upgraded_copy) == "$target|false" ]]
fingerprint upgraded_copy "$out/upgraded.columns" > "$out/upgraded-restored.rows"
diff -u "$out/upgraded.rows" "$out/upgraded-restored.rows" > "$out/upgraded-restore.diff"
integrity upgraded_copy upgraded-restored
diff -u "$out/after.constraints" "$out/upgraded-restored.constraints" > "$out/upgraded-constraints.diff"
diff -u "$out/after.indexes" "$out/upgraded-restored.indexes" > "$out/upgraded-indexes.diff"
(cd "$out" && sha256sum baseline-restored.dump upgraded.dump > archives.sha256 && sha256sum -c archives.sha256)
dbstatus=PASS
if [[ ${WRAPLINK_APP_TEST:-NO} == YES ]]; then
  step=application
  create_db previous_on_upgraded
  restore previous_on_upgraded "$out/upgraded.dump" > "$out/app-restore.log" 2>&1
  apps=FAIL
  for copy in upgraded_copy previous_on_upgraded; do
    sql "$copy" < "$platform/scripts/financial-preflight.sql" > "$out/$copy-before-app.txt"
  done
  bash "$here/financial-app-test.sh" "$net" "$tmp/pg.env" "$out"
  [[ $(version rollback_copy) == "$initial" && $(version upgraded_copy) == "$target|false" ]]
  sql upgraded_copy < "$platform/scripts/financial-preflight.sql" > "$out/app-preflight.txt"
  [[ $(version previous_on_upgraded) == "$target|false" ]]
  sql previous_on_upgraded < "$platform/scripts/financial-preflight.sql" > "$out/app-rollback-preflight.txt"
  if ((v >= 147)); then
    sql rollback_copy < "$platform/scripts/financial-preflight.sql" > "$out/app-original-preflight.txt"
  fi
  for copy in rollback_copy upgraded_copy previous_on_upgraded; do
    [[ $(sql "$copy" -c "SELECT enabled FROM payment_method_settings WHERE method='crypto'") == f ]]
  done
  apps=PASS
fi
printf 'Database PASS. Application smoke and rollback %s.\n' "$apps" > "$out/result.txt"
cat "$out/result.txt"
