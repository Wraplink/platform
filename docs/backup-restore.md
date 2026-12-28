# Production backup and restore

See the [secure database rehearsal toolkit](financial-rehearsal.md) for read-only inspection, backup, sanitization and offline recovery tests.

Backups include a PostgreSQL custom-format logical dump, the `mailqueue`, `mailkeys`, and `dnsqueryspool` Docker named volumes, generated non-secret platform configuration, and optional Let's Encrypt files. The `.env` secrets file is deliberately excluded; back it up separately in a secure secrets store. Edge nodes and external storage are not included.

## Install on Debian 13

Run from the central production host (assumes checkout at `/home/wraplink/platform`):

```bash
sudo install -m 0644 systemd/wraplink-backup.service /etc/systemd/system/
sudo install -m 0644 systemd/wraplink-backup.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now wraplink-backup.timer
sudo systemctl start wraplink-backup.service
sudo systemctl status wraplink-backup.service
sudo systemctl list-timers wraplink-backup.timer
```

Default backup directory: `/var/backups/wraplink`. Configure `WRAPLINK_BACKUP_DIR` and `WRAPLINK_BACKUP_RETENTION_DAYS` in `.env`. Daily schedule is 03:00 Asia/Tehran, with missed runs caught up after reboot. Root-only directory permissions are recommended.

## Restore

First make an independent copy of current data. Ensure enough disk space and schedule downtime. Restore is destructive and **does not automatically restart services**.

```bash
sudo bash scripts/restore.sh /var/backups/wraplink/20261124T000000Z
```

Replace the example ID with a real backup directory. The script checks SHA-256 hashes, asks for explicit confirmation, stops application writers, restores PostgreSQL, then restores selected volumes. Review `platform-config.tar.gz`, `letsencrypt.tar.gz`, and `certbot.tar.gz` manually; they are not automatically overwritten. Restore `.env` separately from your secrets store, then deploy normally.

**Limitations:** Named volume identifiers assume Compose project name `wraplink`. Volume tar archives are not transactional while services are running, so mail queue and DNS spool may be inconsistent. For strict consistency, pause mail and DNS writers during the volume snapshot or back them up in a maintenance window. The database dump itself is transactionally consistent. Backup files on the same host do not protect against host failure: replicate encrypted copies to an off-host destination and test recovery regularly. Keep retention appropriate to legal and operational requirements.

## Admin configuration factory reset

**Admin → Config → Factory reset** restores an explicit set of database-backed configuration settings; it is not a database wipe. The reset preview lists current and factory values for the chosen scope:

- Network: Gaming DNS strategy (selective), connection idle timeout (enabled, 120 minutes).
- Payment methods: card enabled, ISP and crypto disabled.
- Email marketing intervals (when present): inactivity 30 days, purchase 7 days, cooldown 7 days.

Before confirming, schedule a maintenance window, run `sudo bash scripts/backup.sh` from the central platform checkout and verify the backup completed successfully. Replicate the backup to secure independent storage. The UI requires explicit confirmation that you performed the backup; it does not remotely execute or verify the host backup script. Only an access administrator with a current password can execute a reset. The preview must still match current settings at execution time.

The backend records the previous and resulting values in `factory_reset_audit` in the same PostgreSQL transaction as the reset. Keep the audit ID displayed in the UI for recovery. A reset does not delete users, credentials, plans, discounts, subscriptions, orders, financial records, DNS domain policies, content protection or infrastructure configuration. Optional email marketing settings are included only when their schema exists. Resetting the Gaming DNS strategy increments the policy revision; allow normal DNS-control synchronization and verify resolution. The new idle timeout may disconnect idle authorizations; payment and marketing settings affect future operations.

For a configuration-only rollback, inspect `factory_reset_audit.settings_before` by audit ID and restore the listed values through the corresponding admin settings pages, then verify behavior. Do not restore an entire production database simply to undo a settings change: this would also rewind unrelated writes. If full database recovery is genuinely needed, follow the restore procedure above.
