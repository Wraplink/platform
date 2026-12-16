#!/usr/bin/env bash
# Disposable Compose project. No host ports and no production .env file.
set -euo pipefail
cd "$(dirname "$0")/.."
backend=$(realpath "${1:-../backend}")
test -r "$backend/migrations/000133_mail_center.up.sql" || { echo "Missing Backend migration 133 in $backend" >&2; exit 1; }
tmp=$(mktemp -d)
project="wlmail$(openssl rand -hex 5)"
dc=(docker compose -p "$project" --env-file "$tmp/test.env" -f compose.yml -f compose.mail.yml -f "$tmp/test.yml")
function cleanup_mail_test() {
  "${dc[@]}" down -v --remove-orphans
  rm -f "$tmp"/{test.env,test.yml,fullchain.pem,privkey.pem}
  rmdir "$tmp"
}
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$tmp/privkey.pem" -out "$tmp/fullchain.pem" -days 2 -subj /CN=mail.example.test -addext subjectAltName=DNS:mail.example.test,DNS:mail,DNS:dovecot 2>/dev/null
export MAIL_DB_PASSWORD=$(openssl rand -hex 32)
export MAIL_CENTER_KEY=$(openssl rand -hex 32)
export POSTGRES_DB=mailtest POSTGRES_USER=wl POSTGRES_PASSWORD=$(openssl rand -hex 24)
export MAIL_DOMAINS=example.test,second.test MAIL_HOSTNAME=mail.example.test MAIL_DOMAIN=example.test
export MAIL_CERT_DIR="$tmp" DNS_CONTROL_API_TOKEN=$(openssl rand -hex 24)
export TEST_MAIL_ID="$project" TEST_MAIL_PASSWORD=$(openssl rand -hex 24)
export MAIL_PROXY_ENABLED=false MAIL_POSTFIX_MODE=foreground
touch "$tmp/test.env"
cat >"$tmp/test.yml" <<YAML
services:
  backend:
    env_file: !override [$tmp/test.env]
  postgres:
    image: postgres:17
  mail:
    ports: !reset []
    environment:
      MAIL_ALLOWED_NETWORK: 10.244.199.0/24
  probe:
    image: python:3.12-alpine
    networks: [mailnet, mailbox]
    environment: [TEST_MAIL_ID, TEST_MAIL_PASSWORD]
    volumes:
      - $tmp/fullchain.pem:/ca.pem:ro
  gotest:
    image: golang:1.26-alpine
    networks: [private,mailnet,mailbox]
    working_dir: /app
    volumes:
      - $backend:/app:ro
      - $tmp/fullchain.pem:/ca.pem:ro
    environment:
      SSL_CERT_FILE: /ca.pem
      MAIL_TEST_DATABASE_URL: postgres://wl:$POSTGRES_PASSWORD@postgres/mailtest?sslmode=disable
      MAIL_TLS_NAME: mail.example.test
      MAIL_CENTER_ENABLED: "true"
      MAIL_DOMAINS: "$MAIL_DOMAINS"
      MAIL_CENTER_KEY: "$MAIL_CENTER_KEY"
networks:
  mailnet:
    ipam:
      config: !override [{subnet: 10.244.199.0/24}]
YAML
trap cleanup_mail_test EXIT
"${dc[@]}" up -d --wait postgres
function fixture_sql() {
  "${dc[@]}" exec -T postgres psql -X -q -U wl -d mailtest -v ON_ERROR_STOP=1
}
cat "$backend"/migrations/*.up.sql | fixture_sql
fixture_sql <<SQL
CREATE ROLE mail_lookup LOGIN PASSWORD '$MAIL_DB_PASSWORD';
GRANT SELECT ON mail_directory,mail_routes TO mail_lookup;
INSERT INTO mail_domains VALUES ('example.test'),('second.test');
INSERT INTO mail_accounts(address,display_name,quota_bytes,password_hash,secret)
SELECT addr,'Test',5000000,'{PLAIN}$TEST_MAIL_PASSWORD','x' FROM unnest(ARRAY['one@example.test','two@second.test','copy@example.test']) addr;
INSERT INTO mail_aliases(address,account_id) SELECT 'help@example.test',id FROM mail_accounts WHERE address='one@example.test';
UPDATE mail_accounts SET forward_to='two@second.test' WHERE address='copy@example.test';
SQL
"${dc[@]}" up -d --wait --build dovecot mail rspamd
function probe_mail() {
  "${dc[@]}" run --rm -T probe python - "$@" < scripts/test-mail-center.py
}
probe_mail
"${dc[@]}" restart dovecot
sleep 4
probe_mail verify
"${dc[@]}" run --rm -T gotest go test -count=1 -v ./internal/mailcenter
