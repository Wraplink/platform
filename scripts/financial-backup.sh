#!/usr/bin/env bash
# Invoke from the running central Platform root. Never source .env.
set -Eeuo pipefail
set +x
umask 077
[[ $# == 3 || $# == 4 ]] || { echo 'inspect PROJECT BACKEND_MAIN | backup PROJECT BACKEND_MAIN NEW_DIRECTORY' >&2; exit 2; }
mode=$1
project=$2
backend=$(realpath "$3")
[[ $project =~ ^[a-z0-9][a-z0-9_-]*$ && -s .env && -f compose.yml ]]
[[ $mode == inspect && $# == 3 || $mode == backup && $# == 4 ]]
[[ $(git -C "$backend" branch --show-current) == main ]]
bash "$(dirname "$0")/check-financial-release.sh" "$backend"
id=$(docker ps -q --filter "label=com.docker.compose.project=$project" --filter label=com.docker.compose.service=postgres)
[[ $id && $id != *$'\n'* ]]
[[ $(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$id") == "$PWD" ]]
IFS=, read -ra files <<<"$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$id")"
dc=(docker compose --project-directory "$PWD" --env-file .env -p "$project")
for f in "${files[@]}"; do [[ -f $f ]]; dc+=(-f "$f"); done
full=$("${dc[@]}" ps -q postgres)
[[ $full == "$id"* && $full != *$'\n'* ]]
pg() {
  "${dc[@]}" exec -T -e 'PGOPTIONS=-c default_transaction_read_only=on -c lock_timeout=5s' postgres sh -ec \
    'exec "$@" -U "$POSTGRES_USER" -d "$POSTGRES_DB"' sh "$@"
}
server_number=$(pg psql -XqAt -v ON_ERROR_STOP=1 -c 'SHOW server_version_num')
[[ $server_number =~ ^17[0-9]{4}$ ]] || { echo 'STOP: PostgreSQL 17 required' >&2; exit 1; }
state=$(pg psql -XqAt -v ON_ERROR_STOP=1 -c 'SELECT version,dirty FROM public.schema_migrations')
printf 'migration|dirty\n%s\n' "$state"
pg psql -X -v ON_ERROR_STOP=1 <<'SQL'
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SHOW server_version;
SHOW transaction_read_only;
SELECT pg_database_size(current_database()) AS bytes;
SELECT extname,extversion FROM pg_extension ORDER BY 1;
SELECT format('SELECT %L AS relation,count(*) AS records FROM public.%I',tablename,tablename)
FROM pg_tables WHERE schemaname='public' AND tablename ~ '^(users$|plans$|user_subscriptions$|orders|discount_|payment|wallet_|card_transfer|crypto_|financial_|free_plan_)' ORDER BY tablename
\gexec
ROLLBACK;
SQL
[[ $state =~ ^(13[89]|14[0-9]|150|151|152)\|f$ ]] || { echo 'Dirty or unsupported source' >&2; exit 1; }
[[ $state != '151|f' || -s "$backend/migrations/000151_route_policy_revision.up.sql" ]]
[[ $state != '152|f' || -s "$backend/migrations/000152_node_lifecycle.up.sql" ]]
for path in "$backend"/migrations/*.up.sql; do
  name=${path##*/}
  if ((10#${name%%_*} > ${state%|f})); then printf 'Pending %s\n' "$name"; fi
done
[[ $mode == backup ]] || exit 0
[[ ${WRAPLINK_ENCRYPTED_STORAGE:-} == YES && $4 == /* && ! -e $4 && ! -L $4 ]]
parent=$(realpath -e "$(dirname "$4")")
[[ $parent/ != "$PWD/"* && $(stat -c %a "$parent") == 700 && -O $parent ]]
if git -C "$parent" rev-parse --git-dir >/dev/null 2>&1; then exit 1; fi
mkdir -m700 -- "$4"
pg pg_dump -Fc --no-owner --no-privileges > "$4/raw.partial"
"${dc[@]}" exec -T postgres pg_restore --list < "$4/raw.partial" >/dev/null
(cd "$4"; mv raw.partial raw.dump; sha256sum raw.dump > raw.sha256; sha256sum -c raw.sha256; cat raw.sha256)
