# Financial rollout plan

Merge Backend first, then Web, then Platform. Platform compose.yml runs migrate against services/backend/migrations before startup. Check the actual service checkout revisions. Never deploy from a stale copy.

Backend migrations 10 and 12 store plan prices, wallet balances and payments as bigint minor units with currency. Subscriptions snapshot prices for purchase and renewal. Keep historical values and codes untouched. wallet_card_handler assumes IRR. payment_method_settings uses card/isp/crypto, distinct from payment method identifiers. deposit_service settles development deposits. Review handlers decide manual receipts. No production gateway callback route was identified in httpserver. Confirm each provider contract before enabling it.

First add an opt-in currency catalog, exact arithmetic and immutable records. Then add validated rate history and fixed plan prices, followed by dated tax and fee rules. Feed the existing checkout_handler discount quote's payable amount into calculations. Grouped checkout locks subscriptions, rejects discounts and mixed currencies. Bind payment verification to immutable attempts before activation. Extend section_grants and existing HTTP routes before exposing admin controls and customer quotes. operation_reports already groups gross payments by currency and Tehran day. Reconcile tax separately before reporting revenue.

Web plan-format, Basket, Checkout, Orders and PaymentReview use IRR versus two decimals. AdminPlans defaults to IRR and Wallet uses an IRR constant. Replace formatting with exact localized minor-unit rendering, then integrate Config and customer selection after API verification. Test all migrations against PostgreSQL, replay callbacks and refunds, check authorization and exercise both locales before enabling anything. No jurisdiction inference from currency or IP. Legal rules require operator review.

## Initial staging check

Back up PostgreSQL and rehearse recovery first. With Backend migrations through 142 applied, run
`psql -X "$TEST_DATABASE_URL" -f scripts/financial-preflight.sql` from Platform.
This read-only check rejects missing views and enabled switches. Compare its currency inventory with gateway statements and the previous release. Stop on discrepancies. A code alone cannot establish Rial versus Toman units. Keep all switches off until checkout, permissions, payment verification and reconciliation are connected. No provider credentials or new environment variables are required for this stage. Roll back application binaries first and retain the additive tables if populated.
