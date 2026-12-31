# Unified release approval checklist

**Production is on hold.** Use this sequence once for Finance, Cryptocurrency and Session-Based Edge Affinity. Only main revisions qualify. No rollout or activation follows from a successful CI run.

The operator reports schema 150. Verify the ledger, the session-only proxy constraint and trigger, and all 209 SQL files. Do not replay 150, restore revoked credentials or reintroduce legacy proxy listeners.

## Synthetic evidence

Backend [#164](https://github.com/Wraplink/backend/pull/164) corrected nullable confirmation dates and bounded retries on SQLSTATE 40001. The rehearsal upgrades a synthetic 138 archive through 150 and independently restores 150 without replay. A disposable database exercises eight concurrent requests, insufficient funds, queued subscriptions and a forced post-debit failure. Only a passing run on the reviewed main sources qualifies.

A PostgreSQL 17 fixture at 138 passed backup, independent restore, upgrades through 149, row and financial comparisons and baseline rollback restore. The [container workflow](../.github/workflows/release-rehearsal.yml) rebuilds Backend and Web on disposable runners. Read the successful main run's `synthetic-image-identities` artifact for checkout SHAs, local Docker image IDs, BuildKit exporter digests and SHA-256 hashes of temporary image archives. The Docker exporter may report the config ID again. Classic Docker can identify an image by config hash, while containerd can use a manifest or index. The verifier hashes the saved config, follows the single-platform OCI descriptor chain when present and verifies layer digests. A reserialized exporter manifest requires matching BuildKit descriptor and verified config metadata. The archive index and tar hashes describe the local export. No image is pushed, so no registry manifest digest exists for these builds. Preserve approved operator builds separately with their exact public build arguments, platform, hashes and archives.

The restored test account exercises login, subscription and payment history, wallet reads and a retried legacy purchase. Both wallet reads require currency=IRR. Two POSTs with the same idempotency key must produce one linked debit, one successful payment, one active subscription and the expected remaining balance. A separate upgraded database clone runs Backend TestFinanceHTTP with synthetic card receipts, discounts, order creation, refunds and settlement. The [network workflow](../.github/workflows/proxy-deploy-check.yml) checks the reviewed main revisions in isolated network namespaces, including Gaming and Developer IPv4/IPv6, SOCKS and proxy lifecycle. No actual payment processor or customer connection is involved.

## Operator sequence

1. Check the [source inventory and configuration](finance-production-upgrade.md#1-release-evidence) against the actual main SHAs. Keep the base Compose configuration, omit the crypto overlay and provider credentials, preserve card/ISP settings and Gaming DNS policy, and require false for crypto policy, crypto method and edge settings. Stop on drift. Never rewrite the ledger or regenerate checksums.
2. Follow [offline rehearsal steps 1–3](financial-rehearsal.md) on the specified separate hosts. Use the [recovery inventory](finance-production-upgrade.md#4-authorized-operator-inventory-and-secure-backup-read-only-against-production) for roles, config, old images and PITR. Protect every archive. Never send production-derived material to Actions. Use the automated application option with verified candidate and previous IDs. Keep per-step timings, lock observations, original-column hashes and financial comparisons private.
3. Complete [extended application checks](finance-production-upgrade.md#6-application-rehearsal-and-exact-image-evidence) on disposable copies using the exact archived images. Use synthetic credentials because sanitization removes credentials. Check old Web with new Backend before testing both previous images. Complete [fleet acceptance](edge-acceptance.md) for installed versions. Record PS5, real application and ISP tests separately. Any missing evidence blocks release.
4. **Stop for deployment approval.** After separate authorization follow [central maintenance](finance-production-upgrade.md#7-production-upgrade-commands--not-authorized) and the [fleet insertion points](edge-release.md#choose-one-maintenance-procedure). Freeze writes, verify backup, skip migrations, check 150 clean and financial integrity, then Backend, drained agents one at a time, controllers one at a time and Web. Preserve the compatible proxy unless a separately rehearsed change is needed. Never start a second central helper. Reconcile before reopening.
5. If required and approved, [roll back applications](finance-production-upgrade.md#8-rollback-and-disaster-recovery) in reverse order, retaining 150 and new records. Stop for recovery approval if previous binaries are incompatible. Never use a sanitized backup for recovery.

## Acceptance gate and evidence

- [x] Six Finance/Crypto PRs merged and current component CI green.
- [x] 139–150 source/dependency review, manifest inventory and pending-file checksum review.
- [x] Disabled default and optional crypto overlay review.
- [ ] Actual production schema version/dirty/installed hashes confirmed, exact pending list determined.
- [ ] Authorized sanitized production-derived archive, provenance, checksum and secure storage confirmed.
- [ ] Real isolated restore at 150 without migration replay, restore timings and lock behavior recorded.
- [ ] Zero unexplained per-row, financial aggregate, constraint/index, permission or reconciliation differences; actual units verified.
- [ ] Exact revision/image identities and tested binaries archived; old Web/Backend rollback and independent restore pass.
- [ ] Isolated full-stack compatibility and live acceptance plan approved; existing payment methods and DNS/Edge/Proxy behavior preserved.
- [ ] Operator reviews actual production overlays, freeze, independent backup, rollback and maintenance plan.
- [ ] Explicit production deployment approval. Crypto/affinity activation is a separate gate and not included.

**NO-GO** until these gates pass. Return only non-sensitive evidence (baseline/dirty, pending versions, pass/fail and migration/restore timings, source revisions, image IDs/digests, discrepancy counts). Do not share raw dumps, financial totals, customer hashes, secrets or rendered configuration in the release PR. This is a prepared procedure, not a claim that the production restore, application test or rollback was executed.
