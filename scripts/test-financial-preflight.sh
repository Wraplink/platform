#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${FINANCE_TEST_DATABASE_URL:?must point at isolated wraplink_preflight database}"
sql() { psql -XqAt -v ON_ERROR_STOP=1 "$FINANCE_TEST_DATABASE_URL" "$@"; }
[[ "$(sql -c 'SELECT current_database()')" == wraplink_preflight ]]
[[ "$(sql -c "SELECT count(*) FROM pg_tables WHERE schemaname='public'")" == 0 ]]
sql <<'SQL'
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
sql -c "UPDATE payment_method_settings SET enabled=true"
if sql -f financial-preflight.sql; then echo 'Preflight accepted enabled crypto method' >&2; exit 1; fi
sql <<'SQL'
UPDATE payment_method_settings SET enabled=false;
CREATE TABLE crypto_settings(policy jsonb);
INSERT INTO crypto_settings VALUES('{"Enabled":true}');
SQL
if sql -f financial-preflight.sql; then echo 'Preflight accepted enabled crypto policy' >&2; exit 1; fi
sql -c "UPDATE crypto_settings SET policy=jsonb_build_object('Enabled',false)"
sql -f financial-preflight.sql
summary=$(sql -f financial-inventory.sql)
grep -Fxq 'payment/succeeded,USD,2,130' <<<"$summary"
grep -Fxq 'payment/succeeded,IRR,1,125' <<<"$summary"
sql -c 'UPDATE financial_settings SET tax_enabled=true'
if sql -f financial-preflight.sql; then echo 'Preflight accepted active switches' >&2; exit 1; fi
