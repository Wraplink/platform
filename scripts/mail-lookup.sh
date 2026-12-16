#!/usr/bin/env bash
# Run after the Backend migration, with the same Compose arguments as deploy.
set -euo pipefail
cd "$(dirname "$0")/.."
dc=(docker compose --env-file .env -f compose.yml -f compose.mail.yml)
password=$("${dc[@]}" config --environment | sed -n 's/^MAIL_DB_PASSWORD=//p')
[[ "$password" =~ ^[a-zA-Z0-9_-]{32,128}$ ]] || { echo "Set a random MAIL_DB_PASSWORD (32–128 URL-safe characters)" >&2; exit 1; }
# Do not expose the lookup password in process arguments.
{
 printf "\\\\set lookup_secret '%s'\n" "$password"
 cat <<'SQL'
BEGIN;
SET LOCAL log_statement = 'none';
SELECT 'CREATE ROLE mail_lookup LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname='mail_lookup') \gexec
ALTER ROLE mail_lookup LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION PASSWORD :'lookup_secret';
GRANT SELECT ON mail_directory, mail_routes TO mail_lookup;
COMMIT;
SQL
} | "${dc[@]}" exec -T postgres sh -c 'exec psql -X -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
