#!/usr/bin/env python3
"""No arguments, external archives, network access or private repositories."""
import hashlib
import importlib.util
import os
from pathlib import Path
import subprocess as sp
import tempfile
import time
import unittest
from unittest.mock import patch

here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('sanitize', here/'financial-sanitize.py')
s = importlib.util.module_from_spec(spec)
spec.loader.exec_module(s)


def docker(*args, **kw):
    return s.run('docker', *args, **kw)


class Toolkit(unittest.TestCase):
    def test_checksum(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d)/'fixture'
            p.write_bytes(b'fixture')
            p.chmod(0o600)
            expected = s.digest(p)
            s.verify(p,expected)
            p.write_bytes(b'corrupt')
            with self.assertRaises(SystemExit):
                s.verify(p,expected)

    def test_confirmation(self):
        result = sp.run(['bash',here/'rehearse-financial-database.sh','a','b','c','d'],
                        env={'PATH':os.environ['PATH']},stderr=sp.DEVNULL)
        self.assertEqual(result.returncode,2)

    def test_notification_schema_pin(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            calls = []
            def sql(db, query):
                calls.append((db, query))
                return 't' if present else 'f'

            present = False
            s.install_notification_schema(sql, root)
            self.assertEqual([db for db, _ in calls], ['raw'])
            present = True
            path = root/'internal/emailnotifications/schema.sql'
            path.parent.mkdir(parents=True)
            path.write_text('SELECT 1;')
            with self.assertRaises(SystemExit):
                s.install_notification_schema(sql, root)
            self.assertFalse(any(db == 'reference' for db, _ in calls))
            with patch.object(s, 'EMAIL_SCHEMA', hashlib.sha256(path.read_bytes()).hexdigest()):
                s.install_notification_schema(sql, root)
            self.assertEqual(calls[-1], ('reference', 'SELECT 1;\nUPDATE email_notification_global SET enabled=false;'))

    def test_projection_and_rollback(self):
        pg = docker('run','-d','--network=none','--pull=never','--log-driver=none',
                    '--tmpfs','/var/lib/postgresql/data','-e','POSTGRES_HOST_AUTH_METHOD=trust',
                    'postgres:17-alpine','-c','listen_addresses=').decode().strip()
        self.addCleanup(docker,'rm','-fv',pg)
        def sql(db,q):
            return docker('exec','-i',pg,'psql','-XqAt','-U','postgres','-v','ON_ERROR_STOP=1',db,
                          input=(q+'\n').encode()).decode().strip()
        for _ in range(60):
            try:
                docker('exec',pg,'sh','-ec','test "$(cat /proc/1/comm)" = postgres && pg_isready -q -U postgres')
                break
            except sp.CalledProcessError:
                time.sleep(1)
        for db in ['raw','clean','rollback']:
            sql('postgres','CREATE DATABASE '+db)
        ddl = """
        CREATE TABLE users(id uuid PRIMARY KEY, email text UNIQUE, last_login_ip inet);
        CREATE TABLE user_credentials(user_id uuid REFERENCES users,password_hash text);
        CREATE TABLE user_subscriptions(id uuid PRIMARY KEY,user_id uuid REFERENCES users,order_number bigint);
        CREATE SEQUENCE wraplink_order_number_seq START WITH 100001;
        CREATE TABLE payments(id uuid PRIMARY KEY,subscription_id uuid REFERENCES user_subscriptions,
          amount_minor bigint,currency text,metadata jsonb,provider_reference text);
        CREATE TABLE financial_quote(id uuid PRIMARY KEY,breakdown jsonb);
        -- Operational proxy rows never cross the allowlist projection.
        CREATE TABLE proxy_credentials(id uuid PRIMARY KEY, proxy_node_id text, proxy_protocol text,
            custom_password_hash text, applied_at timestamptz);
        CREATE TABLE network_ip_approvals(id uuid PRIMARY KEY, client_ip inet, proxy_node_id text, proxy_protocol text);
        CREATE TABLE proxy_tunnel_tickets(credential_id uuid REFERENCES proxy_credentials, node_id text);
        CREATE VIEW active_proxy_ip_authorizations AS SELECT id FROM proxy_credentials WHERE applied_at IS NOT NULL;
        CREATE VIEW ready_proxy_ip_nodes AS SELECT proxy_node_id FROM proxy_credentials WHERE false;
        CREATE FUNCTION enforce_proxy_binding() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN RETURN NEW; END $$;
        CREATE TRIGGER proxy_binding BEFORE INSERT ON proxy_tunnel_tickets FOR EACH ROW EXECUTE FUNCTION enforce_proxy_binding();
        CREATE TABLE email_notification_outbox(id bigint PRIMARY KEY,payload jsonb);
        CREATE TABLE email_notification_delivery_attempts(
            outbox_id bigint REFERENCES email_notification_outbox ON DELETE CASCADE,error_code text);
        CREATE TABLE email_notification_publications(id uuid PRIMARY KEY,body text);
        CREATE TABLE email_notification_publication_recipients(
            publication_id uuid REFERENCES email_notification_publications ON DELETE CASCADE,user_id uuid);
        CREATE TABLE email_notification_known_devices(user_id uuid,device_token_hash text);
        """
        sql('clean',ddl)
        sql('raw',ddl+"""
        INSERT INTO users VALUES(gen_random_uuid(),'canary@example.org','192.0.2.1');
        INSERT INTO proxy_credentials VALUES(gen_random_uuid(),'canary-proxy','tls','canary-hash',now());
        INSERT INTO network_ip_approvals VALUES(gen_random_uuid(),'192.0.2.1','canary-proxy','tls');
        INSERT INTO proxy_tunnel_tickets SELECT id,proxy_node_id FROM proxy_credentials;
        INSERT INTO email_notification_outbox VALUES(1,'{"secret":"canary"}');
        INSERT INTO email_notification_delivery_attempts VALUES(1,'canary');
        INSERT INTO email_notification_publications VALUES(gen_random_uuid(),'canary');
        INSERT INTO email_notification_publication_recipients SELECT p.id,u.id FROM email_notification_publications p,users u;
        INSERT INTO email_notification_known_devices SELECT id,'canary' FROM users;
        INSERT INTO user_credentials SELECT id,'canary' FROM users;
        INSERT INTO user_subscriptions SELECT gen_random_uuid(),id,100001 FROM users;
        INSERT INTO payments SELECT gen_random_uuid(),id,9223372036854775807,'IRR','{"private":{"key":"canary","ip":"192.0.2.1"}}','canary' FROM user_subscriptions;
        INSERT INTO financial_quote VALUES(gen_random_uuid(),'{"tax_minor":12,"customer_fee":3,"merchant_fee":0,"pricing":[{"code":"canary","original_minor":100}],"rate":{"rate":1.0000000000000001}}');
        """)
        s.compare(sql('raw', s.PROXY_DEFINITIONS), sql('clean', s.PROXY_DEFINITIONS))
        sql('raw', 'ALTER TABLE proxy_tunnel_tickets DISABLE TRIGGER proxy_binding')
        with self.assertRaises(SystemExit):
            s.compare(sql('raw', s.PROXY_DEFINITIONS), sql('clean', s.PROXY_DEFINITIONS))
        sql('raw', 'ALTER TABLE proxy_tunnel_tickets ENABLE TRIGGER proxy_binding')
        for add,drop in [('CREATE TABLE unknown(x text)','DROP TABLE unknown'),
                         ('ALTER TABLE email_notification_outbox ADD extra text',
                          'ALTER TABLE email_notification_outbox DROP extra'),
                         ('ALTER TABLE users ADD secret text','ALTER TABLE users DROP secret')]:
            sql('raw',add)
            with self.assertRaises(SystemExit):
                s.project(sql,docker,pg,{})
            sql('raw',drop)
        rows = {}
        s.project(sql,docker,pg,rows)
        self.assertEqual(rows['payments'],1)
        with self.assertRaises(sp.CalledProcessError):
            sql('raw',"""SELECT scrub.quote('{"api_key":"canary"}')""")
        for payload in ('{"pricing":[{"api_key":"canary"}]}',
                        '{"tax_rule":{"secret":null}}',
                        '{"rate":{"rate":"canary"}}',
                        '{"pricing":[{"code":{"secret":"canary"}}]}',
                        '{"customer_fee":{"token":"canary"}}'):
            with self.assertRaises(sp.CalledProcessError):
                sql('raw',f"SELECT scrub.quote('{payload}')")
        dump = docker('exec',pg,'pg_dump','-U','postgres','-Fc','clean')
        with self.assertRaises(sp.CalledProcessError):
            docker('exec','-i',pg,'pg_restore','-1','-U','postgres','-d','rollback',input=dump[:100])
        with self.assertRaises(sp.CalledProcessError):
            sql('clean',"BEGIN; DELETE FROM payments; SELECT 1/0; COMMIT;")
        self.assertEqual(sql('clean','SELECT count(*) FROM payments'),'1')
        sql('clean','DELETE FROM payments')
        docker('exec','-i',pg,'pg_restore','-1','-U','postgres','-d','rollback',input=dump)
        for table in ('outbox', 'delivery_attempts', 'publications', 'publication_recipients', 'known_devices'):
            self.assertEqual(sql('rollback', 'SELECT count(*) FROM email_notification_'+table), '0')
        with self.assertRaises(sp.CalledProcessError):
            sql('rollback', "INSERT INTO email_notification_delivery_attempts VALUES(1,'orphan')")
        for table in ('proxy_credentials', 'network_ip_approvals', 'proxy_tunnel_tickets'):
            self.assertEqual(sql('rollback', 'SELECT count(*) FROM '+table), '0')
        data = docker('exec',pg,'pg_dump','-U','postgres','--data-only','rollback')
        for marker in [b'canary',b'192.0.2.1']:
            self.assertNotIn(marker,data)
        for marker in [b'@example.invalid',b'1.0000000000000001',b'"tax_minor": 12',b'"customer_fee": 3']:
            self.assertIn(marker,data)
        self.assertEqual(sql('rollback',"""SELECT amount_minor,currency FROM payments p
            JOIN user_subscriptions s ON p.subscription_id=s.id JOIN users u ON s.user_id=u.id"""),
            '9223372036854775807|IRR')


if __name__=='__main__':
    unittest.main()
