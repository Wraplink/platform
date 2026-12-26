\set ON_ERROR_STOP on
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
-- Only aggregated amounts leave the database. Compare on a quiescent restored copy.
COPY (
 SELECT source,currency,count(*) AS records,sum(amount)::text AS total_minor
 FROM (
  SELECT 'payment/'||status AS source,currency,amount_minor AS amount FROM payments UNION ALL
  SELECT 'subscription/'||status,currency,price_minor FROM user_subscriptions UNION ALL
  SELECT 'plan',currency,price_minor FROM plans UNION ALL
  SELECT 'wallet',currency,balance_minor FROM wallet_accounts UNION ALL
  SELECT 'deposit/'||status,currency,amount_minor FROM wallet_deposits UNION ALL
  SELECT 'ledger/'||direction,currency,amount_minor FROM wallet_transactions UNION ALL
  SELECT 'receipt/'||r.status,s.currency,r.payable_minor FROM card_transfer_receipts r JOIN user_subscriptions s ON s.id=r.subscription_id
 ) money GROUP BY source,currency ORDER BY source,currency
) TO STDOUT WITH CSV HEADER;
ROLLBACK;
