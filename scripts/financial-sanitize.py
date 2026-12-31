#!/usr/bin/env python3
"""Offline, disposable PostgreSQL projection. Only trusted, authenticated archives."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import subprocess as sp
import signal
import time

MANIFEST = '6b64c37e00a43d52813e3c91031105be5ed9f260342d351e3e178ee9bb4a5300'
EMAIL_SCHEMA = '2748ccd0afda0257d69b97bf013e7cbd05a6442448e9624ecfedc37f1075b275'
# Every object (including omitted ones) must match the pinned migrations.
# A column absent from this projection never carries source data.
POLICY = {
    'card_transfer_receipts': (
        'id user_id subscription_id status discount_id discount_minor payable_minor created_at reviewed_at payment_card_id payment_group_id',
        'filename content_type receipt_bytes'),
    'crypto_invoices': (
        'id subscription_id user_id quote_id total tax inclusive price fee discount discount_id due rate expires_at created_at state next_poll paid confirmations settled_at revision',
        'policy gateway_id address'),
    'crypto_transfers': (
        'invoice_id',
        'network txid'),
    'discount_codes': (
        'id discount_type discount_value currency active starts_at expires_at max_redemptions redemptions created_at assigned_user_id',
        'code'),
    'discount_redemptions': (
        'id discount_id user_id subscription_id amount_minor created_at',
        ''),
    'financial_attempt': (
        'id subscription_id method currency amount_minor taxable_minor tax_bps tax_minor customer_fee merchant_fee total_minor tax_version fee_version rate_id base_code base_minor payment_currency gateway_units created_at expires_at quote_id',
        'request_key gateway_code'),
    'financial_audit': (
        'version changed_at',
        'actor entity previous_value new_value'),
    'financial_capture': (
        'attempt_id payment_id provider_fee_minor conversion_fee_minor settlement_currency settlement_minor',
        'provider_reference'),
    'financial_currency': (
        'code iso_code decimals increment_minor display_format enabled is_default is_base sort_order',
        'name_en name_fa symbol'),
    'financial_fee': (
        'version currency method enabled fixed_minor bps minimum_minor maximum_minor basis payer validity',
        ''),
    'financial_method': (
        'method currency gateway_decimals unit_divisor min_units max_units enabled',
        'gateway_code'),
    'financial_preference': (
        'user_id currency updated_at',
        ''),
    'financial_price': (
        'plan_id currency price_minor enabled',
        ''),
    'financial_quote': (
        'id user_id prices currency discount_minor rate_id base_code base_minor gateway_units created_at expires_at',
        'codes discount_code breakdown gateway_code'),
    'financial_rate': (
        'id base currency rate observed_at effective_at',
        'source'),
    'financial_refund': (
        'attempt_id currency amount_minor recorded_at',
        'reference'),
    'financial_reservation': (
        'quote_id card_id started_at',
        ''),
    'financial_settings': (
        'singleton multicurrency tax_enabled fees_enabled',
        ''),
    'financial_settlement': (
        'attempt_id settlement_currency settlement_minor provider_fee_minor conversion_fee_minor recorded_at',
        'reference'),
    'financial_source': (
        'base currency refresh_seconds max_age_seconds',
        'provider'),
    'financial_submission': (
        'quote_id submitted_at',
        ''),
    'financial_tax': (
        'version enabled bps inclusive tax_fee validity',
        'jurisdiction name'),
    'financial_tax_profile': (
        'user_id exempt',
        'jurisdiction'),
    'free_plan_claims': (
        'id user_id plan_id starter_policy_id state assigned_at reservation_expires_at activated_at subscription_id',
        'source plan_code'),
    'payment_cards': (
        'id active created_at updated_at',
        'card_number cardholder_name bank_name'),
    'payment_method_settings': (
        'method enabled updated_at',
        ''),
    'payments': (
        'id user_id subscription_id method amount_minor currency status completed_at created_at updated_at',
        'idempotency_key provider_reference metadata'),
    'plans': (
        'id price_minor currency duration_days data_limit_bytes active sort_order created_at updated_at is_popular archived_at unlimited_bandwidth publish_at',
        'code name description'),
    'starter_plan_policies': (
        'id plan_id enabled priority trial_duration_seconds reservation_ttl_seconds created_at updated_at',
        'region assignment_trigger activation_trigger'),
    'user_subscriptions': (
        'id user_id plan_id price_minor currency duration_days data_limit_bytes used_bytes status starts_at expires_at activated_at cancelled_at created_at updated_at order_number unlimited_bandwidth',
        'plan_code plan_name plan_description'),
    'users': (
        'id created_at updated_at',
        'failed_login_attempts locked_until last_login_at last_login_ip email full_name email_verified account_status'),
    'wallet_accounts': (
        'user_id currency balance_minor created_at updated_at',
        ''),
    'wallet_card_receipts': (
        'id deposit_id user_id payment_card_id status reviewer_id reviewed_at created_at',
        'filename content_type receipt_bytes'),
    'wallet_deposits': (
        'id user_id amount_minor currency status payment_id completed_at created_at updated_at',
        'provider idempotency_key provider_reference'),
    'wallet_transactions': (
        'id user_id currency payment_id direction amount_minor balance_after_minor created_at',
        'reason idempotency_key'),
}

CATALOG = """
SELECT n.nspname,c.relname,c.relkind,a.attname,format_type(a.atttypid,a.atttypmod),
 a.attnotnull,a.attidentity,a.attgenerated
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
LEFT JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped
WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname !~ '^pg_(toast|temp_)'
 AND c.relkind IN ('r','p','f','v','m','S')
ORDER BY 1,2,4
"""
RULES = """
SELECT conrelid::regclass::text,conname,pg_get_constraintdef(oid),convalidated
 FROM pg_constraint WHERE connamespace='public'::regnamespace
UNION ALL SELECT tablename,indexname,indexdef,true FROM pg_indexes WHERE schemaname='public'
ORDER BY 1,2,3
"""
# Migration 150 adds security-sensitive executable definitions that the column
# and constraint/index comparison alone cannot establish. The comparison is
# against the pinned migrations restored on the same PostgreSQL major.
PROXY_DEFINITIONS = """
SELECT 'view',c.relname::text,pg_get_viewdef(c.oid)
FROM pg_class c WHERE c.relnamespace='public'::regnamespace AND c.relkind='v'
 AND c.relname IN ('active_proxy_ip_authorizations','ready_proxy_ip_nodes')
UNION ALL
SELECT 'function',p.proname::text,pg_get_functiondef(p.oid)
FROM pg_proc p WHERE p.oid=to_regprocedure('public.enforce_proxy_binding()')
UNION ALL
SELECT 'trigger',t.tgname::text,pg_get_triggerdef(t.oid)||':'||t.tgenabled::text
FROM pg_trigger t WHERE t.tgrelid=to_regclass('public.proxy_tunnel_tickets')
 AND t.tgname='proxy_binding'
ORDER BY 1,2
"""

# The salt lives only in the isolated raw cluster. Never copy source DDL.
MASK = """
CREATE SCHEMA scrub;
CREATE FUNCTION scrub.token(text) RETURNS text LANGUAGE sql IMMUTABLE STRICT AS
$$ SELECT left(encode(sha256(convert_to('@SALT@'||$1,'UTF8')),'hex'),24) $$;
CREATE FUNCTION scrub.quote(j jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE k text; v jsonb; result jsonb := '{}';
BEGIN
 IF jsonb_typeof(j)<>'object' THEN RAISE EXCEPTION 'unexpected quote'; END IF;
 FOR k,v IN SELECT * FROM jsonb_each(j) LOOP
  IF v='null' AND k IN ('jurisdiction','rate','tax_rule','fee_rule','fee_version','tax_version',
    'effective_at','maximum_minor','method','currency','base_code') THEN NULL;
  ELSIF k='pricing' THEN
   SELECT jsonb_agg(scrub.quote(x) ORDER BY i) INTO v FROM jsonb_array_elements(v) WITH ORDINALITY a(x,i);
  ELSIF k IN ('switches','fee_rule','tax_rule') OR (k='rate' AND jsonb_typeof(v)='object') THEN
   v:=scrub.quote(v);
  ELSIF k IN ('amount_minor','taxable_minor','tax_bps','tax_minor','customer_fee','merchant_fee',
    'total_minor','tax_version','fee_version','gateway_decimals','unit_divisor','decimals','base_decimals',
    'increment_minor','config_version','duration_days','data_limit_bytes','original_minor','version',
    'bps','minimum_minor','maximum_minor','fixed_minor','id','rate') AND jsonb_typeof(v)='number' THEN NULL;
  ELSIF k IN ('enabled','exempt','inclusive','tax_fee','unlimited_bandwidth','multicurrency','tax_enabled',
    'fees_enabled','singleton') AND jsonb_typeof(v)='boolean' THEN NULL;
  ELSIF k IN ('currency','base','base_code','original_currency','iso_code') AND v#>>'{}' ~ '^[A-Z]{3}$' THEN NULL;
  ELSIF k='plan_id' THEN v:=to_jsonb((v#>>'{}')::uuid);
  ELSIF k IN ('observed_at','effective_at') THEN v:=to_jsonb((v#>>'{}')::timestamptz);
  ELSIF k='validity' THEN v:=to_jsonb((v#>>'{}')::tstzrange);
  ELSIF k IN ('strategy','basis','payer','method','display_format') AND
    v#>>'{}' IN ('fixed','catalog','rate','order','net','gross','customer','merchant','card','isp','crypto','symbol','code','name','toman') THEN NULL;
  ELSIF k IN ('code','source','jurisdiction','gateway_code','name','symbol') AND jsonb_typeof(v)='string' THEN v:=to_jsonb(scrub.token(v#>>'{}'));
  ELSE RAISE EXCEPTION 'unreviewed quote field'; END IF;
  result:=result||jsonb_build_object(k,v);
 END LOOP;
 RETURN result;
END $$;
"""


def mask(table, c):
    if c in ('locked_until','last_login_at','last_login_ip','previous_value','new_value'):
        return 'NULL'
    if c in ('assignment_trigger','activation_trigger') or (table=='free_plan_claims' and c=='source'):
        return c  # constrained enums
    if c in ('code','discount_code') and table in ('financial_quote','discount_codes'):
        return f"CASE WHEN {c}='' THEN '' ELSE upper(scrub.token({c})) END"
    fixed = {
        'failed_login_attempts':'0', 'email_verified':'false', 'account_status':"'disabled'",
        'email':"scrub.token(id::text)||'@example.invalid'", 'metadata':"'{}'::jsonb",
        'filename':"'removed.pdf'", 'content_type':"'application/pdf'", 'receipt_bytes':"decode('00','hex')",
        'card_number':"lpad(row_number() over(order by id)::text,16,'0')",
        'codes':"ARRAY(SELECT scrub.token(x) FROM unnest(codes) WITH ORDINALITY a(x,i) ORDER BY i)",
        'breakdown':'scrub.quote(breakdown)', 'policy':"""'{"Enabled":false}'::jsonb""",
    }
    if c in fixed:
        return fixed[c]
    if c in 'actor entity full_name name name_en name_fa symbol bank_name cardholder_name description plan_name plan_description'.split():
        return "'removed'"
    return f'scrub.token({c})'


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def run(*args, **kwargs):
    return sp.run(args, check=True, stderr=sp.DEVNULL, stdout=kwargs.pop('stdout', sp.PIPE),
                  **kwargs).stdout


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1048576), b''):
            h.update(chunk)
    return h.hexdigest()


def verify(path, expected):
    require(path.is_file() and path.stat().st_mode & 0o077 == 0 and
            digest(path) == expected, 'Check archive permissions and independently recorded SHA-256')


def compare(actual, expected):
    require(actual == expected, 'Unexpected schema, columns, constraints or indexes')


def install_notification_schema(sql, backend):
    # Optional Backend startup DDL is outside the numbered migrations.
    # Only install the reviewed schema on the reference. Never copy its rows.
    if sql('raw', "SELECT to_regclass('public.email_notification_outbox') IS NOT NULL") == 't':
        ddl = (backend/'internal/emailnotifications/schema.sql').read_bytes()
        require(hashlib.sha256(ddl).hexdigest() == EMAIL_SCHEMA, 'Unreviewed notification schema')
        sql('reference', ddl.decode() + "\nUPDATE email_notification_global SET enabled=false;")


def project(sql, docker, pg, report):
    for query in (CATALOG, RULES):
        compare(sql('raw', query), sql('clean', query))
    cols = {}
    for row in sql('clean', CATALOG).splitlines():
        ns, t, kind, c, *_ = row.split('|')
        if ns == 'public' and kind == 'r' and t in POLICY:
            cols.setdefault(t, []).append(c)
    require('payments' in cols and 'users' in cols, 'Missing core tables')
    sql('raw', MASK.replace('@SALT@', secrets.token_hex(32)))
    sql('clean', 'TRUNCATE ' + ','.join(cols) + ' CASCADE')
    for t, fields in cols.items():
        safe, masked = [s.split() for s in POLICY[t]]
        require(set(fields) <= set(safe + masked), 'Unclassified field in '+t)
        names = ','.join(fields)
        expressions = ','.join(c if c in safe else mask(t,c) for c in fields)
        # Materialize once, then compare sorted projections across the COPY boundary.
        sql('raw', f'CREATE TABLE scrub.{t} (LIKE public.{t}); '
                   f'INSERT INTO scrub.{t} ({names}) SELECT {expressions} FROM public.{t}')
        docker('exec',pg,'sh','-ec', f"""
set -o pipefail
psql -Xq -v ON_ERROR_STOP=1 -U postgres raw -c 'COPY scrub.{t} ({names}) TO STDOUT' |
psql -Xq -v ON_ERROR_STOP=1 -U postgres clean -c 'SET session_replication_role=replica' -c 'COPY public.{t} ({names}) FROM STDIN'
""")
        def fingerprint(db, relation, columns):
            query = f'SELECT to_jsonb(r)::text FROM (SELECT {columns} FROM {relation}) r ORDER BY 1'
            return docker('exec',pg,'sh','-ec','set -o pipefail; psql -XqAt -v ON_ERROR_STOP=1 -U postgres "$1" -c "$2" | sha256sum','sh',db,query)
        for relation, projection in [('public.',','.join(c for c in fields if c in safe)),('scrub.',names)]:
            require(fingerprint('raw',relation+t,projection)==fingerprint('clean','public.'+t,projection),
                    'Projection mismatch in '+t)
        report[t] = int(sql('clean',f'SELECT count(*) FROM {t}'))
    sql('clean', r"""
SELECT setval('wraplink_order_number_seq',greatest(100000,max(order_number))) FROM user_subscriptions;
SELECT format('SELECT setval(%L,max(%I)) FROM %I HAVING max(%I)>0',
 pg_get_serial_sequence(table_name,column_name),column_name,table_name,column_name)
FROM information_schema.columns WHERE table_schema='public' AND is_identity='YES'
\gexec
""")


def main():
    p = argparse.ArgumentParser()
    p.add_argument('backend',type=Path)
    p.add_argument('archive',type=Path)
    p.add_argument('sha256')
    p.add_argument('output',type=Path)
    p.add_argument('--confirm-discard-lab',action='store_true',required=True)
    args = p.parse_args()
    os.umask(0o077)
    def interrupt(*_):
        raise SystemExit('Interrupted')
    signal.signal(signal.SIGTERM, interrupt)
    signal.signal(signal.SIGHUP, interrupt)
    require(os.getenv('WRAPLINK_ISOLATED_LAB')=='YES' and not os.getenv('CI'), 'Dedicated offline lab required')
    backend = args.backend.resolve()
    out = args.output.absolute()
    for path in (args.archive.resolve(),out.resolve()):
        require(all(not (d/'.git').exists() for d in path.parents), 'Keep data outside Git')
    for parent in (args.archive.resolve().parent, out.parent):
        require(parent.stat().st_uid == os.geteuid() and parent.stat().st_mode & 0o077 == 0,
                'Require operator-owned private directories')
    verify(args.archive,args.sha256)
    migrations = backend/'migrations'
    require(digest(backend/'scripts/edge-release.sha256')==MANIFEST,'Unreviewed migration set')
    run('sha256sum','--strict','--quiet','-c','scripts/edge-release.sha256',cwd=backend)
    require(set(x.name for x in migrations.iterdir()) ==
            {Path(x.split()[1]).name for x in (backend/'scripts/edge-release.sha256').read_text().splitlines()},
            'Unexpected migration files')

    def docker(*a, **kw):
        return run('docker','--host=unix:///var/run/docker.sock',*a,**kw)
    require(not docker('ps','-q','--filter','label=com.docker.compose.project=wraplink'),
            'WrapLink project detected on lab host')
    require(not docker('ps','-q','--filter','label=com.docker.compose.service=backend'),
            'Running backend detected')
    out.mkdir(mode=0o700)
    report = {}
    pg = None
    stage = 'startup'
    try:
        pg = docker('run','--rm','-d','--pull=never','--network=none','--log-driver=none',
                    '--tmpfs','/var/lib/postgresql/data:rw,size=70%','-e','POSTGRES_HOST_AUTH_METHOD=trust',
                    'postgres:17-alpine','-c','listen_addresses=').decode().strip()
        def sql(db,query):
            return docker('exec','-i',pg,'psql','-XqAt','-v','ON_ERROR_STOP=1','-U','postgres',db,
                          input=(query+'\n').encode()).decode().strip()
        for _ in range(90):
            try:
                docker('exec',pg,'sh','-ec','test "$(cat /proc/1/comm)" = postgres && pg_isready -q -U postgres')
                break
            except sp.CalledProcessError:
                time.sleep(1)
        for db in ('raw','clean','verify','reference'):
            sql('postgres','CREATE DATABASE '+db+' TEMPLATE template0')
        def restore(db,path):
            with path.open('rb') as f:
                docker('exec','-i',pg,'pg_restore','-1','-e','-Fc','--no-owner','--no-acl','-U','postgres','-d',db,stdin=f)
        stage = 'raw restore'
        with args.archive.open('rb') as f:
            toc = docker('exec','-i',pg,'pg_restore','--list',stdin=f)
        require(re.search(rb'Dumped from database version: 17[. ]',toc), 'PostgreSQL 17 required')
        restore('raw',args.archive)
        version = sql('raw','SELECT version,dirty FROM schema_migrations')
        require(re.fullmatch(r'(13[89]|14[0-9]|150)\|f',version),'Dirty or unsupported schema')
        v = int(version.split('|')[0])
        stage = 'trusted schema reconstruction'
        # Run migrate on loopback only. No raw database credentials or host mounts.
        tool = docker('create','--network=none','--pull=never','migrate/migrate:v4.18.3').decode().strip()
        try:
            binary = docker('cp',tool+':/usr/local/bin/migrate','-')
            docker('exec','-i',pg,'tar','xf','-','-C','/tmp',input=binary)
        finally:
            docker('rm','-v',tool)
        docker('cp',str(migrations),pg+':/tmp/migrations')
        docker('exec',pg,'/tmp/migrate','-path','/tmp/migrations','-database',
               'postgres://postgres@/reference?host=/var/run/postgresql&sslmode=disable','goto',str(v))
        stage = 'allowlist projection'
        install_notification_schema(sql, backend)
        # Normalize PostgreSQL array casts through the same dump/restore cycle.
        docker('exec',pg,'sh','-ec','set -o pipefail; pg_dump -Fc -U postgres reference | pg_restore -1 -e -U postgres -d clean')
        if v >= 147:
            sql('raw', Path(__file__).with_name('financial-preflight.sql').read_text())
        else:
            require(sql('raw',"SELECT enabled FROM payment_method_settings WHERE method='crypto'")=='f','Crypto enabled')
        if v >= 150:
            compare(sql('raw', PROXY_DEFINITIONS), sql('clean', PROXY_DEFINITIONS))
        project(sql,docker,pg,report)
        stage = 'constraint validation'
        tmp = out/'quarantine.partial'
        with tmp.open('xb') as f:
            docker('exec',pg,'pg_dump','-Fc','--no-owner','--no-acl','-U','postgres','clean',stdout=f)
        restore('verify',tmp)
        compare(sql('verify',RULES),sql('clean',RULES))
        if v >= 150:
            compare(sql('verify', PROXY_DEFINITIONS), sql('clean', PROXY_DEFINITIONS))
            sql('verify', Path(__file__).with_name('financial-preflight.sql').read_text())
        for t, count in report.items():
            require(int(sql('verify',f'SELECT count(*) FROM {t}'))==count,'Restored count mismatch')
        (out/'projection.json').write_text(json.dumps(dict(version=v,rows=report),indent=2)+'\n')
        (out/'sanitized.sha256').write_text(digest(tmp)+'  sanitized.dump\n')
        tmp.rename(out/'sanitized.dump')
    except sp.CalledProcessError:
        raise SystemExit('Stopped during '+stage+' (database output withheld)') from None
    finally:
        if pg:
            docker('rm','-fv',pg)


if __name__=='__main__':
    main()
