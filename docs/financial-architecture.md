# WrapLink financial architecture

See the [secure database rehearsal toolkit](financial-rehearsal.md) for read-only inspection, backup, sanitization and offline recovery tests.

The release requires Backend migrations 140–147. Merge Backend, Web and Platform in that order after approval. Platform runs migrations from its separate services/backend checkout. Verify both service revisions before deployment.

Plan prices, subscription snapshots, payments and wallet balances use integer minor units with currency codes. Preserve historical amounts and verify bank units independently. The wallet card flow uses whole IRR. Never infer a Toman conversion from a currency label alone.

Multi-currency, tax and fees default to off. Rates are entered manually. Configured checkout uses manual card review. ISP and cryptocurrency processors remain disabled. Recording refunds and settlements causes no external transfer. There are no new environment variables or provider credentials. Keep jurisdiction and exemption decisions with authorized operators.

## Initial staging check

Back up PostgreSQL and rehearse recovery first. With Backend migrations through 147 applied, run
`psql -X "$TEST_DATABASE_URL" -f scripts/financial-preflight.sql` from Platform.
This read-only check rejects missing views and enabled switches. Compare its currency inventory with gateway statements and the previous release. Stop on discrepancies. A code alone cannot establish Rial versus Toman units. Keep all switches off until checkout, permissions, payment verification and reconciliation are connected. No provider credentials or new environment variables are required for this stage. Roll back application binaries first and retain the additive tables if populated.

## Rollout and recovery

1. Merge Backend, Web, Platform in order after approval. Verify the exact Backend checkout mounted by the compose migrate service contains migrations 140 through 147. No automatic exchange-rate service, key or payment worker is needed. Leave ISP and crypto disabled. The database holds all switches.
2. Before maintenance, restore a recent backup to an isolated environment with mail, external integrations and user traffic disabled. Verify the restore first. Set TEST_DATABASE_URL to this copy only. Run `psql -Xq "$TEST_DATABASE_URL" -f scripts/financial-inventory.sql > before.csv`. The output contains aggregate financial information and must remain private.
3. Apply the standard Backend migration runner on the copy, repeat the inventory into after.csv and run `diff -u before.csv after.csv`. Stop on any difference. Verify preflight, card receipt review, wallet history, renewal and a disabled-switch quote. Confirm legacy units from bank statements. The old wallet uses whole IRR, but that does not establish historical plan currencies.
4. After the approved deployment, enable only verified payment currency pairs, then enable each switch independently. Configure a base, a default, card support and at least one active destination card first. Check one complete staging lifecycle including refund recording. Repeat inventory and reconcile by currency before rollout.
5. On mismatches stop new transfers, reconcile all initiated attempts and receipts, and disable switches. Keep the compatible Backend available to resolve pending review. Restore the earlier Web version first. Do not drop populated historical tables or replay a backup over newer payment records. Roll back empty migrations in descending order only. Refusal to drop records requires a forward repair.

A new payment adapter must specify currency, scaling, minimum, maximum, independent settlement and authenticated verification. No crypto network, token address or chain precision is assumed. The current three-letter catalog and nine-decimal limit require a reviewed schema extension for tokens outside those limits.

## Release gates

Check that services/backend and services/web actually point at the reviewed commits. These directories are independent checkouts, not the top-level Backend and Web feature branches. Do not start migration from an older checkout. Confirm the restore contains the correct schema_migrations version and no dirty flag before moving forward. Verify 144 by applying through 143, capturing the inventory, applying 144, rolling it back on the disposable copy and applying it again. Compare every inventory before continuing to 147. After a successful rehearsal, archive the private comparison and review discrepancies with finance. A passing synthetic CI test is not a production restore verification.

## Migration numbering and draft databases

Backend main uses 139 for the factory reset audit. The financial catalog and pricing now share 140. Verify that the release checkout includes 000139_factory_reset and exactly one up/down pair per version through 147. A checkout missing 139 is unsuitable for upgrading an installation already at 139.

If an earlier draft installed the financial catalog at 139, stop before running migrations. Compare the schema and version history with a backup. Rebuild only disposable fixtures. Retained installations need an individually reviewed recovery plan. Never force a version, rerun catalog creation over populated tables or remove audit records to pass a down migration.
