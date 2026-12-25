# Financial rollout plan

Merge Backend first, then Web, then Platform. Platform compose.yml runs migrate against services/backend/migrations before startup. Check the actual service checkout revisions. Never deploy from a stale copy.

Backend migrations 10 and 12 store plan prices, wallet balances and payments as bigint minor units with currency. Subscriptions snapshot prices for purchase and renewal. Keep historical values and codes untouched. wallet_card_handler assumes IRR. payment_method_settings uses card/isp/crypto, distinct from payment method identifiers. deposit_service settles development deposits. Review handlers decide manual receipts. No production gateway callback route was identified in httpserver. Confirm each provider contract before enabling it.

First add an opt-in currency catalog, exact arithmetic and immutable records. Then add validated rate history and fixed plan prices, followed by dated tax and fee rules. Feed the existing checkout_handler discount quote's payable amount into calculations. Grouped checkout locks subscriptions, rejects discounts and mixed currencies. Bind payment verification to immutable attempts before activation. Extend section_grants and existing HTTP routes before exposing admin controls and customer quotes. operation_reports already groups gross payments by currency and Tehran day. Reconcile tax separately before reporting revenue.

Web plan-format, Basket, Checkout, Orders and PaymentReview use IRR versus two decimals. AdminPlans defaults to IRR and Wallet uses an IRR constant. Replace formatting with exact localized minor-unit rendering, then integrate Config and customer selection after API verification. Test all migrations against PostgreSQL, replay callbacks and refunds, check authorization and exercise both locales before enabling anything. No jurisdiction inference from currency or IP. Legal rules require operator review.

## Initial staging check

Back up PostgreSQL and rehearse recovery first. With Backend migrations through 147 applied, run
`psql -X "$TEST_DATABASE_URL" -f scripts/financial-preflight.sql` from Platform.
This read-only check rejects missing views and enabled switches. Compare its currency inventory with gateway statements and the previous release. Stop on discrepancies. A code alone cannot establish Rial versus Toman units. Keep all switches off until checkout, permissions, payment verification and reconciliation are connected. No provider credentials or new environment variables are required for this stage. Roll back application binaries first and retain the additive tables if populated.

## Rollout and recovery

1. Merge Backend, Web, Platform in order after approval. Verify the exact Backend checkout mounted by the compose migrate service contains migrations 139 through 147. No automatic exchange-rate service, key or payment worker is needed. Leave ISP and crypto disabled. The database holds all switches.
2. Before maintenance, restore a recent backup to an isolated environment with mail, external integrations and user traffic disabled. Verify the restore first. Set TEST_DATABASE_URL to this copy only. Run `psql -Xq "$TEST_DATABASE_URL" -f scripts/financial-inventory.sql > before.csv`. The output contains aggregate financial information and must remain private.
3. Apply the standard Backend migration runner on the copy, repeat the inventory into after.csv and run `diff -u before.csv after.csv`. Stop on any difference. Verify preflight, card receipt review, wallet history, renewal and a disabled-switch quote. Confirm legacy units from bank statements. The old wallet uses whole IRR, but that does not establish historical plan currencies.
4. After the approved deployment, enable only verified payment currency pairs, then enable each switch independently. Configure a base, a default, card support and at least one active destination card first. Check one complete staging lifecycle including refund recording. Repeat inventory and reconcile by currency before rollout.
5. On mismatches stop new transfers, reconcile all initiated attempts and receipts, and disable switches. Keep the compatible Backend available to resolve pending review. Restore the earlier Web version first. Do not drop populated historical tables or replay a backup over newer payment records. Roll back empty migrations in descending order only. Refusal to drop records requires a forward repair.

A new payment adapter must specify currency, scaling, minimum, maximum, independent settlement and authenticated verification. No crypto network, token address or chain precision is assumed. The current three-letter catalog and nine-decimal limit require a reviewed schema extension for tokens outside those limits.

## Release gates

Check that services/backend and services/web actually point at the reviewed commits. These directories are independent checkouts, not the top-level Backend and Web feature branches. Do not start migration from an older checkout. Confirm the restore contains the correct schema_migrations version and no dirty flag before moving forward. Verify 144 by applying through 143, capturing the inventory, applying 144, rolling it back on the disposable copy and applying it again. Compare every inventory before continuing to 147. After a successful rehearsal, archive the private comparison and review discrepancies with finance. A passing synthetic CI test is not a production restore verification.
