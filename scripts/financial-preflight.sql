\set ON_ERROR_STOP on
BEGIN READ ONLY;
DO $$
DECLARE
 v bigint;
BEGIN
 SELECT version INTO STRICT v FROM schema_migrations;
 IF v IS NULL OR v NOT BETWEEN 147 AND 152 OR EXISTS (
   SELECT FROM schema_migrations WHERE dirty IS DISTINCT FROM false
 ) THEN RAISE EXCEPTION 'dirty or unreviewed financial schema'; END IF;
 IF (SELECT count(*) FROM financial_settings)<>1 OR EXISTS(
   SELECT FROM financial_settings WHERE multicurrency IS DISTINCT FROM false
   OR tax_enabled IS DISTINCT FROM false OR fees_enabled IS DISTINCT FROM false
 ) THEN RAISE EXCEPTION 'initial rollout requires all finance switches off'; END IF;
 IF (SELECT count(*) FROM payment_method_settings WHERE method='crypto') <> 1 OR
    EXISTS (SELECT FROM payment_method_settings WHERE method='crypto' AND enabled IS DISTINCT FROM false)
 THEN RAISE EXCEPTION 'initial rollout requires disabled crypto payment method'; END IF;
 -- Required tables must exist at their migration version. A missing relation
 -- aborts the transaction instead of silently skipping its safety check.
 IF v >= 148 THEN
  IF (SELECT count(*) FROM crypto_settings) <> 1 OR NOT EXISTS (
    SELECT FROM crypto_settings WHERE singleton AND policy->'Enabled' = 'false'::jsonb
  ) THEN RAISE EXCEPTION 'initial rollout requires disabled crypto policy'; END IF;
 ELSIF to_regclass('crypto_settings') IS NOT NULL THEN
  RAISE EXCEPTION 'unexpected crypto policy before migration 148';
 END IF;
 IF v >= 149 THEN
  IF (SELECT count(*) FROM network_domain_policy_revision) <> 1 OR NOT EXISTS (
    SELECT FROM network_domain_policy_revision WHERE singleton AND edge_settings->'enabled' = 'false'::jsonb
  ) THEN RAISE EXCEPTION 'initial rollout requires disabled edge affinity'; END IF;
 ELSIF to_regclass('network_edge_affinity') IS NOT NULL THEN
  RAISE EXCEPTION 'unexpected affinity schema before migration 149';
 END IF;
 -- Schema 150 adds a fail-closed session binding. Merely changing the ledger
 -- must never make an older schema pass the preflight.
 IF v >= 150 THEN
  IF (SELECT count(*) FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid
      WHERE c.relnamespace='public'::regnamespace AND a.attnum>0 AND NOT a.attisdropped
      AND (c.relname::text,a.attname::text,format_type(a.atttypid,a.atttypmod)) IN (
       ('proxy_credentials','proxy_node_id','text'),
       ('proxy_credentials','proxy_protocol','text'),
       ('proxy_credentials','applied_at','timestamp with time zone'),
       ('network_ip_approvals','proxy_node_id','text'),
       ('network_ip_approvals','proxy_protocol','text')
      )) <> 5 OR NOT EXISTS (
       SELECT FROM pg_constraint WHERE conrelid=to_regclass('public.proxy_credentials')
       AND conname='proxy_active_session_only' AND contype='c' AND convalidated
      ) OR NOT EXISTS (
       SELECT FROM pg_trigger WHERE tgrelid=to_regclass('public.proxy_tunnel_tickets')
       AND tgname='proxy_binding' AND tgfoid=to_regprocedure('public.enforce_proxy_binding()')
       AND NOT tgisinternal AND tgenabled IN ('O','A')
      ) OR NOT EXISTS (
       SELECT FROM pg_index WHERE indexrelid=to_regclass('public.proxy_pending_node_idx')
       AND indrelid=to_regclass('public.proxy_credentials') AND indisvalid AND indisready
      ) OR NOT EXISTS (
       SELECT FROM pg_class WHERE oid=to_regclass('public.active_proxy_ip_authorizations') AND relkind='v'
      ) OR NOT EXISTS (
       SELECT FROM pg_class WHERE oid=to_regclass('public.ready_proxy_ip_nodes') AND relkind='v'
      ) THEN RAISE EXCEPTION 'session-only proxy schema incomplete'; END IF;
 END IF;
 IF v >= 152 AND (to_regclass('network_node_events') IS NULL OR to_regclass('network_dns_admin') IS NULL OR to_regclass('network_excluded_addresses') IS NULL OR to_regclass('network_proxy_recovery') IS NULL OR to_regprocedure('network_node_synced(text,text)') IS NULL) THEN RAISE EXCEPTION 'node lifecycle schema incomplete'; END IF;
 IF v >= 151 AND ((SELECT count(*) FROM pg_trigger
   WHERE tgrelid=to_regclass('public.network_route_assignments')
   AND tgname IN ('route_revision_insert','route_revision_update','route_revision_delete')
   AND tgfoid=to_regprocedure('public.bump_effective_route_revision()')
   AND tgenabled IN ('O','A') AND NOT tgisinternal) <> 3
   OR EXISTS (SELECT FROM pg_trigger WHERE tgrelid=to_regclass('public.network_route_assignments')
              AND tgname='network_route_assignment_revision_change')) THEN
   RAISE EXCEPTION 'missing effective route revision safeguards';
 END IF;
 IF to_regclass('financial_preference') IS NULL OR to_regclass('financial_reservation') IS NULL OR to_regclass('financial_settlement') IS NULL OR to_regclass('financial_report') IS NULL OR to_regclass('financial_plan_prices') IS NULL THEN
  RAISE EXCEPTION 'financial migrations incomplete';
 END IF;
END $$;
-- Inventory only. Never infer units or rewrite balances from these counts.
SELECT source,currency,count(*) records FROM (
 SELECT 'payments' source,currency FROM payments UNION ALL
 SELECT 'subscriptions',currency FROM user_subscriptions UNION ALL
 SELECT 'plans',currency FROM plans UNION ALL
 SELECT 'wallets',currency FROM wallet_accounts UNION ALL
 SELECT 'deposits',currency FROM wallet_deposits UNION ALL
 SELECT 'wallet transactions',currency FROM wallet_transactions
) inventory GROUP BY source,currency ORDER BY source,currency;
ROLLBACK;
