#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${FINANCE_TEST_DATABASE_URL:?must point at isolated wraplink_preflight database}"
sql() { psql -XqAt -v ON_ERROR_STOP=1 "$FINANCE_TEST_DATABASE_URL" "$@"; }
[[ "$(sql -c 'SELECT current_database()')" == wraplink_preflight ]]
[[ "$(sql -c "SELECT count(*) FROM pg_tables WHERE schemaname='public'")" == 0 ]]
sql <<'SQL'
CREATE TABLE schema_migrations(version bigint, dirty boolean DEFAULT false);
INSERT INTO schema_migrations VALUES(147);
CREATE TABLE network_domain_policy_revision(singleton boolean PRIMARY KEY,edge_settings jsonb);
CREATE TABLE payment_method_settings(method text PRIMARY KEY,enabled boolean);
INSERT INTO payment_method_settings VALUES('crypto',false);
CREATE TABLE financial_settings(multicurrency boolean,tax_enabled boolean,fees_enabled boolean);
INSERT INTO financial_settings VALUES(false,false,false);
CREATE TABLE financial_plan_prices(id int);
CREATE TABLE financial_report(id int);
CREATE TABLE financial_settlement(id int);
CREATE TABLE financial_preference(id int);
CREATE TABLE financial_reservation(id int);
CREATE TABLE payments(currency text,status text,amount_minor bigint);
CREATE TABLE user_subscriptions(id int,currency text,status text,price_minor bigint);
CREATE TABLE plans(currency text,price_minor bigint);
CREATE TABLE wallet_accounts(currency text,balance_minor bigint);
CREATE TABLE wallet_deposits(currency text,status text,amount_minor bigint);
CREATE TABLE wallet_transactions(currency text,direction text,amount_minor bigint);
CREATE TABLE card_transfer_receipts(subscription_id int,status text,payable_minor bigint);
INSERT INTO payments VALUES ('USD','succeeded',125),('IRR','succeeded',125),('USD','succeeded',5);
SQL
sql -f financial-preflight.sql
reject() {
  if sql -f financial-preflight.sql; then
    echo "Preflight accepted $1" >&2
    exit 1
  fi
}
sql -c "UPDATE payment_method_settings SET enabled=true"
reject 'enabled crypto method'
sql -c "UPDATE payment_method_settings SET enabled=NULL"
reject 'null crypto method'
sql -c "DELETE FROM payment_method_settings"
reject 'missing crypto method'
sql -c "INSERT INTO payment_method_settings VALUES('crypto',false); UPDATE schema_migrations SET version=148"
reject 'missing crypto settings table'
sql -c "CREATE TABLE crypto_settings(singleton boolean PRIMARY KEY, policy jsonb)"
reject 'missing crypto settings row'
for value in '{}' '{"Enabled":true}' '{"Enabled":"false"}' '{"Enabled":null}' '{"enabled":false}'; do
  sql -c "INSERT INTO crypto_settings VALUES(true,'$value') ON CONFLICT(singleton) DO UPDATE SET policy=excluded.policy"
  reject "crypto $value"
done
sql -c "UPDATE crypto_settings SET policy=jsonb_build_object('Enabled',false)"
sql -f financial-preflight.sql
sql -c 'UPDATE schema_migrations SET version=149'
reject 'missing affinity policy'
for value in '{}' '{"enabled":true}' '{"enabled":"false"}' '{"enabled":null}' '{"Enabled":false}'; do
  sql -c "INSERT INTO network_domain_policy_revision VALUES(true,'$value') ON CONFLICT(singleton) DO UPDATE SET edge_settings=excluded.edge_settings"
  reject "affinity $value"
done
sql -c "UPDATE network_domain_policy_revision SET edge_settings=jsonb_build_object('enabled',false)"
sql -f financial-preflight.sql
sql -c 'UPDATE schema_migrations SET dirty=true'
reject 'dirty schema'
sql -c 'UPDATE schema_migrations SET dirty=false,version=150'
reject 'missing session-only proxy schema'
# Synthetic catalog for the 150 preflight. Backend CI separately exercises the
# actual pinned migration and session authorization behavior.
sql <<'SQL'
CREATE TABLE proxy_credentials(id int, proxy_node_id text, proxy_protocol text, applied_at timestamptz);
CREATE TABLE network_ip_approvals(proxy_node_id text, proxy_protocol text);
CREATE TABLE proxy_tunnel_tickets(credential_id int);
CREATE VIEW active_proxy_ip_authorizations AS SELECT id FROM proxy_credentials;
CREATE VIEW ready_proxy_ip_nodes AS SELECT proxy_node_id FROM proxy_credentials;
ALTER TABLE proxy_credentials ADD CONSTRAINT proxy_active_session_only CHECK (id > 0);
CREATE INDEX proxy_pending_node_idx ON proxy_credentials(proxy_node_id);
SQL
reject 'missing proxy binding trigger'
sql <<'SQL'
CREATE FUNCTION enforce_proxy_binding() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RETURN NEW; END $$;
CREATE TRIGGER proxy_binding BEFORE INSERT ON proxy_tunnel_tickets FOR EACH ROW EXECUTE FUNCTION enforce_proxy_binding();
SQL
sql -f financial-preflight.sql
sql -c 'ALTER TABLE proxy_tunnel_tickets DISABLE TRIGGER proxy_binding'
reject 'disabled proxy binding trigger'
sql -c 'ALTER TABLE proxy_tunnel_tickets ENABLE TRIGGER proxy_binding; DROP INDEX proxy_pending_node_idx'
reject 'missing proxy pending index'
sql -c 'CREATE INDEX proxy_pending_node_idx ON proxy_credentials(proxy_node_id); ALTER TABLE network_ip_approvals DROP COLUMN proxy_protocol'
reject 'missing proxy column'
sql -c 'ALTER TABLE network_ip_approvals ADD COLUMN proxy_protocol text; UPDATE schema_migrations SET version=151'
reject 'missing route revision triggers'
sql -c 'UPDATE schema_migrations SET version=152'
reject 'unreviewed future schema'
sql -c 'UPDATE schema_migrations SET version=150'
sql -f financial-preflight.sql
sql -c "UPDATE crypto_settings SET policy=jsonb_build_object('Enabled',true)"
reject 'crypto policy enabled on schema 150'
sql -c "UPDATE crypto_settings SET policy=jsonb_build_object('Enabled',false)"
sql -f financial-preflight.sql
summary=$(sql -f financial-inventory.sql)
grep -Fxq 'payment/succeeded,USD,2,130' <<<"$summary"
grep -Fxq 'payment/succeeded,IRR,1,125' <<<"$summary"
sql -c 'UPDATE financial_settings SET tax_enabled=true'
if sql -f financial-preflight.sql; then echo 'Preflight accepted active switches' >&2; exit 1; fi
