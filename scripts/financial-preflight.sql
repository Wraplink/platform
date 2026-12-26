\set ON_ERROR_STOP on
BEGIN READ ONLY;
DO $$
BEGIN
 IF (SELECT count(*) FROM financial_settings)<>1 OR EXISTS(
   SELECT FROM financial_settings WHERE multicurrency OR tax_enabled OR fees_enabled
 ) THEN RAISE EXCEPTION 'initial rollout requires all finance switches off'; END IF;
 IF NOT EXISTS(SELECT FROM payment_method_settings WHERE method='crypto' AND enabled IS FALSE) THEN
  RAISE EXCEPTION 'initial rollout requires disabled crypto payment method';
 END IF;
 IF to_regclass('crypto_settings') IS NOT NULL THEN
  IF (SELECT count(*) FROM crypto_settings)<>1 OR EXISTS(SELECT FROM crypto_settings WHERE policy->'Enabled' IS DISTINCT FROM 'false'::jsonb) THEN
   RAISE EXCEPTION 'initial rollout requires disabled crypto policy';
  END IF;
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
