#!/bin/sh
set -eu
case "${MAIL_DB_PASSWORD:?}:${POSTGRES_DB:?}" in *[!a-zA-Z0-9_:-]*) exit 1;; esac
case "${MAIL_DOMAINS:?}" in *[!a-zA-Z0-9.,-]*) exit 1;; esac
umask 027
cat >/etc/postfix/recipients.cf <<SQL
hosts = postgres
dbname = $POSTGRES_DB
user = mail_lookup
password = $MAIL_DB_PASSWORD
query = SELECT destination FROM mail_routes WHERE address=lower('%s')
SQL
chgrp postfix /etc/postfix/recipients.cf
sed "s/SELECT destination FROM mail_routes/SELECT address FROM mail_directory/" /etc/postfix/recipients.cf > /etc/postfix/senders.cf
chgrp postfix /etc/postfix/senders.cf
# Only consult the database for configured domains. Leave off-domain relay independent.
printf 'domain = %s\n' "$MAIL_DOMAINS" >>/etc/postfix/recipients.cf
postconf -e "virtual_mailbox_domains = $MAIL_DOMAINS" \
 'virtual_mailbox_maps = proxy:pgsql:/etc/postfix/recipients.cf' \
 'virtual_alias_maps = proxy:pgsql:/etc/postfix/recipients.cf' \
 'virtual_transport = lmtp:unix:shared/lmtp'
postconf -M '2525/inet=2525 inet n - n - - smtpd'
postconf -P '2525/inet/mynetworks=127.0.0.0/8' \
 '2525/inet/smtpd_relay_restrictions=reject_unauth_destination' \
 '2525/inet/smtpd_recipient_restrictions=reject_unauth_destination,reject_unlisted_recipient' \
 '2525/inet/smtpd_milters=inet:rspamd:11332' \
 '2525/inet/smtpd_tls_cert_file=/certs/fullchain.pem' '2525/inet/smtpd_tls_key_file=/certs/privkey.pem'
postconf -M '587/inet=587 inet n - n - - smtpd'
postconf -P '587/inet/smtpd_tls_security_level=encrypt' \
 '587/inet/smtpd_tls_cert_file=/certs/fullchain.pem' '587/inet/smtpd_tls_key_file=/certs/privkey.pem' \
 '587/inet/smtpd_sasl_auth_enable=yes' '587/inet/smtpd_sasl_type=dovecot' \
 '587/inet/smtpd_sasl_path=shared/auth' \
 '587/inet/smtpd_sender_login_maps=pgsql:/etc/postfix/senders.cf' \
 '587/inet/smtpd_sender_restrictions=reject_authenticated_sender_login_mismatch' \
 '587/inet/smtpd_relay_restrictions=permit_sasl_authenticated,reject' \
 '587/inet/smtpd_recipient_restrictions=permit_sasl_authenticated,reject'

# Preserve the existing selector and key. Each participating domain publishes
# the same selector TXT from the persistent volume.
sed -i "s/^Domain .*/Domain $MAIL_DOMAIN,$MAIL_DOMAINS/" /etc/opendkim.conf
postconf -P '2525/inet/smtpd_client_message_rate_limit=120' \
 '587/inet/smtpd_client_message_rate_limit=60' \
 '587/inet/smtpd_sender_restrictions=reject_authenticated_sender_login_mismatch,reject_non_fqdn_sender'
