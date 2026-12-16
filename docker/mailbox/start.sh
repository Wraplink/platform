set -eu
case "${MAIL_DB_PASSWORD:?}" in *[!a-zA-Z0-9_-]*) exit 1;; esac
case "${POSTGRES_DB:?}" in *[!a-zA-Z0-9_-]*) exit 1;; esac
umask 077
cat >/etc/dovecot/sql.conf <<EOF2
driver = pgsql
connect = host=postgres dbname=$POSTGRES_DB user=mail_lookup password=$MAIL_DB_PASSWORD
password_query = SELECT address AS user, password_hash AS password FROM mail_directory WHERE address=lower('%u')
user_query = SELECT '/var/vmail/' || id AS home, '*:bytes=' || quota_bytes AS quota_rule FROM mail_directory WHERE address=lower('%u')
EOF2
chown 5000:5000 /var/vmail
exec dovecot -F
