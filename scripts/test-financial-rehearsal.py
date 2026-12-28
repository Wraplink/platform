#!/usr/bin/env python3
"""No arguments, external archives, network access or private repositories."""
import importlib.util
import os
from pathlib import Path
import subprocess as sp
import tempfile
import time
import unittest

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
        """
        sql('clean',ddl)
        sql('raw',ddl+"""
        INSERT INTO users VALUES(gen_random_uuid(),'canary@example.org','192.0.2.1');
        INSERT INTO user_credentials SELECT id,'canary' FROM users;
        INSERT INTO user_subscriptions SELECT gen_random_uuid(),id,100001 FROM users;
        INSERT INTO payments SELECT gen_random_uuid(),id,9223372036854775807,'IRR','{"private":{"key":"canary","ip":"192.0.2.1"}}','canary' FROM user_subscriptions;
        INSERT INTO financial_quote VALUES(gen_random_uuid(),'{"tax_minor":12,"customer_fee":3,"merchant_fee":0,"pricing":[{"code":"canary","original_minor":100}],"rate":{"rate":1.0000000000000001}}');
        """)
        for add,drop in [('CREATE TABLE unknown(x text)','DROP TABLE unknown'),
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
