#!/usr/bin/env bash
# Disposable, synthetic data only. No production input, ports or shared volumes.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
evidence=${RUNNER_TEMP:?}/release-identities.txt
for dir in . services/backend services/web; do
  printf '%s ' "$dir"
  git -C "$dir" rev-parse HEAD
done | tee "$evidence"
bash scripts/check-financial-release.sh services/backend
bash scripts/test-crypto-compose.sh
python3 -B -m unittest discover -s scripts/affinity
python3 - <<'PY'
from pathlib import Path
import re, subprocess
for name in ['finance-crypto-production-upgrade-rehearsal', 'finance-production-upgrade', 'financial-rehearsal', 'edge-release', 'edge-acceptance']:
    doc = Path('docs', name+'.md').read_text()
    blocks = re.findall(r'^(~~~|```)bash\n(.*?)^\1$', doc, re.M | re.S)
    if not blocks and name != 'finance-crypto-production-upgrade-rehearsal':
        raise SystemExit('Missing Bash examples in '+name)
    for _, block in blocks:
        subprocess.run(['bash','-n'],input=block,text=True,check=True)
PY
lab=$(mktemp -d)
net=wl-review-$(openssl rand -hex 8)
pg=$net-pg
secret=$(openssl rand -hex 32)
cleanup() {
  docker rm -fv "$net-web" "$net-api" "$pg" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
  docker image rm "$net-api" "$net-web" >/dev/null 2>&1 || true
  rm -f "$lab"/{before,after,restored,copy150,dump,dump.sha256,finance.test,env,image.tar,api.json,web.json}
  rmdir "$lab"
}
trap cleanup EXIT
docker buildx build --load --provenance=false --metadata-file "$lab/api.json" -q -f docker/go.Dockerfile -t "$net-api" services/backend
docker buildx build --load --provenance=false --metadata-file "$lab/web.json" -q --build-arg NEXT_PUBLIC_API_BASE_URL= -t "$net-web" services/web
for name in api web; do
  id=$(docker image inspect -f '{{.Id}}' "$net-$name")
  docker image save -o "$lab/image.tar" "$net-$name"
  echo "Verifying $name" | tee -a "$evidence"
  python3 scripts/verify-release-image.py "$lab/image.tar" "$lab/$name.json" "$id" | tee -a "$evidence"
  rm -f "$lab/image.tar"
done
docker pull -q postgres:17-alpine
docker pull -q migrate/migrate:v4.18.3
docker image inspect --format '{{.Id}} {{json .RepoDigests}}' "$net-api" "$net-web" postgres:17-alpine migrate/migrate:v4.18.3
docker network create --internal "$net"
docker run --network "$net" --network-alias postgres --name "$pg" -d -e POSTGRES_USER=lab -e POSTGRES_DB=fixture -e POSTGRES_PASSWORD="$secret" postgres:17-alpine
for i in {1..60}; do
  if docker exec "$pg" pg_isready -h 127.0.0.1 -U lab -d fixture; then break; fi
  sleep 1
done
sql() { docker exec -i "$pg" psql -XqAt -v ON_ERROR_STOP=1 -U lab -d "$1" "${@:2}"; }
migrate() {
  docker run --rm --network "$net" -v "$PWD/services/backend/migrations:/migrations:ro" migrate/migrate:v4.18.3 -path /migrations -database "postgres://lab:$secret@postgres:5432/$1?sslmode=disable" "${@:2}"
}
restore() {
  sha256sum -c "$lab/dump.sha256"
  docker exec "$pg" createdb -U lab "$1"
  docker exec -i "$pg" pg_restore --exit-on-error --single-transaction --no-owner --no-acl -U lab -d "$1" < "$lab/dump"
}
migrate fixture goto 138
sql fixture -c "INSERT INTO users(email,full_name) VALUES ('sample@example.invalid','Synthetic'); INSERT INTO plans(code,name,price_minor,currency,duration_days,data_limit_bytes) VALUES ('lab92','Lab',5400,'IRR',30,1024)"
hash=$(cd services/backend && mkdir -p .lab92 && trap 'rm -f .lab92/main.go; rmdir .lab92' EXIT && cat > .lab92/main.go <<'GO'
package main
import ("backend/internal/password"; "fmt")
func main() { h,e:=password.Hash("Synthetic-test-only-92!"); if e!=nil { panic(e) }; fmt.Print(h) }
GO
go run ./.lab92)
sql fixture -c "UPDATE users SET email_verified=true, account_status='active' WHERE email='sample@example.invalid'; INSERT INTO user_credentials(user_id,password_hash) SELECT id,'$hash' FROM users WHERE email='sample@example.invalid'"
sql fixture <<'SQL'
UPDATE plans SET active=true WHERE code='lab92';
INSERT INTO user_subscriptions(id,user_id,plan_id,plan_code,plan_name,price_minor,currency,duration_days,data_limit_bytes)
SELECT '00000000-0000-4000-8000-000000000092',u.id,p.id,p.code,p.name,p.price_minor,p.currency,p.duration_days,p.data_limit_bytes
FROM users u CROSS JOIN plans p WHERE u.email='sample@example.invalid' AND p.code='lab92';
INSERT INTO wallet_accounts(user_id,currency,balance_minor) SELECT id,'IRR',10000 FROM users WHERE email='sample@example.invalid';
INSERT INTO wallet_transactions(user_id,currency,direction,reason,amount_minor,balance_after_minor,idempotency_key)
SELECT id,'IRR','credit','deposit',10000,10000,'fixture-credit' FROM users WHERE email='sample@example.invalid';
SQL
sql fixture -f - < scripts/financial-inventory.sql > "$lab/before"
docker exec "$pg" pg_dump -Fc -U lab -d fixture > "$lab/dump"
sha256sum "$lab/dump" > "$lab/dump.sha256"
restore upgraded
for v in {139..150}; do
  migrate upgraded up 1
  test "$(sql upgraded -c 'SELECT version,dirty FROM schema_migrations')" = "$v|f"
done
sql upgraded -f - < scripts/financial-inventory.sql > "$lab/after"
diff -u "$lab/before" "$lab/after"
sql upgraded -f - < scripts/financial-preflight.sql
test "$(sql upgraded -c "SELECT edge_settings->'enabled'='false'::jsonb FROM network_domain_policy_revision WHERE singleton")" = t
test "$(sql upgraded -c "SELECT policy->'Enabled'='false'::jsonb FROM crypto_settings WHERE singleton")" = t
restore rollback
test "$(sql rollback -c 'SELECT version,dirty FROM schema_migrations')" = '138|f'
sql rollback -f - < scripts/financial-inventory.sql > "$lab/restored"
diff -u "$lab/before" "$lab/restored"
# Exercise the reported baseline without rerunning migration 150.
docker exec "$pg" pg_dump -Fc -U lab -d upgraded > "$lab/dump"
sha256sum "$lab/dump" > "$lab/dump.sha256"
restore current150
test "$(sql current150 -c 'SELECT version,dirty FROM schema_migrations')" = '150|f'
sql current150 -f - < scripts/financial-preflight.sql
sql current150 -f - < scripts/financial-inventory.sql > "$lab/copy150"
diff -u "$lab/after" "$lab/copy150"
test "$(sql current150 -c "SELECT count(*) FROM pg_index WHERE NOT indisvalid OR NOT indisready")" = 0
test "$(sql current150 -c "SELECT count(*) FROM pg_constraint WHERE NOT convalidated")" = 0
echo 'Verified clean schema 150 restore with no migration replay'
if [[ -f services/backend/migrations/000151_route_policy_revision.up.sql ]]; then
  for direction in up down up; do
    migrate current150 "$direction" 1
    expected=151
    if [[ $direction == down ]]; then expected=150; fi
    test "$(sql current150 -c 'SELECT version,dirty FROM schema_migrations')" = "$expected|f"
    sql current150 -f - < scripts/financial-preflight.sql
  done
  sql current150 -f - < scripts/financial-inventory.sql > "$lab/copy150"
  diff -u "$lab/after" "$lab/copy150"
fi
if [[ -f services/backend/migrations/000152_node_lifecycle.up.sql ]]; then
  for direction in up down up; do
    migrate current150 "$direction" 1
    expected=152
    if [[ $direction == down ]]; then expected=151; fi
    test "$(sql current150 -c 'SELECT version,dirty FROM schema_migrations')" = "$expected|f"
    sql current150 -f - < scripts/financial-preflight.sql
  done
  sql current150 -f - < scripts/financial-inventory.sql > "$lab/copy150"
  diff -u "$lab/after" "$lab/copy150"
fi
docker exec "$pg" createdb -U lab -T current150 wraplink_test
docker exec "$pg" createdb -U lab -T current150 wraplink_finance_http
(cd services/backend && CGO_ENABLED=0 go test -c -o "$lab/finance.test" ./internal/payments)
docker cp "$lab/finance.test" "$pg:/tmp/finance.test"
rm -f "$lab/finance.test"
docker exec -e FINANCE_HTTP_TEST_DATABASE_URL="postgres://lab:$secret@127.0.0.1:5432/wraplink_finance_http?sslmode=disable" "$pg" /tmp/finance.test -test.v -test.run '^TestFinanceHTTP$'
wallet_test() {
  docker exec -e TEST_DATABASE_URL="postgres://lab:$secret@127.0.0.1:5432/wraplink_test?sslmode=disable" "$pg" /tmp/finance.test -test.v -test.run "$1"
}
wallet_test '^TestWalletPaymentPostgres$' | tee "$lab/restored"
grep -q -- '--- PASS: TestWalletPaymentPostgres/concurrent' "$lab/restored"
# Fail after payment and debit, in an independent disposable database.
sql wraplink_test <<'SQL'
CREATE FUNCTION lab_reject_confirmation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'lab post-debit failure' USING ERRCODE='P0001'; END $$;
CREATE TRIGGER lab_reject BEFORE UPDATE OF status ON user_subscriptions FOR EACH ROW
WHEN (NEW.status='confirmed') EXECUTE FUNCTION lab_reject_confirmation();
SQL
if wallet_test '^TestWalletPaymentPostgres$/^retry$' > "$lab/restored" 2>&1; then
  echo 'Expected the synthetic confirmation fault to abort the transaction' >&2
  exit 1
fi
grep 'SQLSTATE=P0001' "$lab/restored"
test "$(sql wraplink_test -c "SELECT s.status,w.balance_minor,(SELECT count(*) FROM payments WHERE user_id=s.user_id),(SELECT count(*) FROM wallet_transactions WHERE user_id=s.user_id AND direction='debit') FROM user_subscriptions s JOIN wallet_accounts w ON w.user_id=s.user_id ORDER BY s.created_at DESC LIMIT 1")" = 'pending_payment|10000|0|0'
echo 'Verified post-debit rollback'
cat >"$lab/env" <<ENV
APP_ENV=development
FRONTEND_URL=http://web:3000
JWT_SECRET=$(openssl rand -hex 48)
SECURE_COOKIES=false
COOKIE_DOMAIN=
PAYMENTS_DEV_SETTLEMENT_KEY=$(openssl rand -hex 48)
NETWORK_USAGE_INGEST_KEY=$(openssl rand -hex 48)
NETWORK_CONTROL_SYNC_KEY=$(openssl rand -hex 48)
DNS_CONTROL_API_URL=http://dns-control:8080
DNS_CONTROL_API_TOKEN=$(openssl rand -hex 48)
WRAPLINK_CRYPTO_ENABLED=false
WRAPLINK_PROXY_ENABLED=false
WRAPLINK_EMAIL_NOTIFICATIONS_ENABLED=false
DATABASE_URL=postgres://lab:$secret@postgres:5432/current150?sslmode=disable
ENV
docker run -d --name "$net-api" --network "$net" --network-alias backend --env-file "$lab/env" -v "$PWD/config/backend.yml:/etc/wraplink/backend.yml:ro" "$net-api" -config /etc/wraplink/backend.yml
docker run -d --name "$net-web" --network "$net" --network-alias web -e BACKEND_INTERNAL_URL=http://backend:7080 "$net-web"
docker exec -i "$net-web" node --input-type=module <<'JS'
for (const url of ['http://backend:7080/health/live','http://backend:7080/api/v1/payment-methods','http://web:3000/en','http://web:3000/fa','http://web:3000/api/v1/plans']) {
  let ok = false
  for (let attempt=0; attempt<30; attempt++) {
    const res = await fetch(url, {signal:AbortSignal.timeout(4000)}).catch(()=>null)
    if (res?.ok) {
      if (url.endsWith('payment-methods') && (await res.json()).methods.crypto !== false) throw Error('Crypto exposed')
      ok=true
      break
    }
    await new Promise(resolve=>setTimeout(resolve,1000))
  }
  if (!ok) throw Error('HTTP check failed for '+url)
  console.log('Verified',url)
}
const base='http://backend:7080/api/v1/'
const login=await fetch(base+'auth/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'sample@example.invalid',password:'Synthetic-test-only-92!'})})
if (!login.ok) throw Error('Login '+login.status)
const {accessToken}=await login.json()
if (!accessToken) throw Error('Missing token')
for (const path of ['me/subscriptions','me/payments','me/wallet?currency=IRR','me/wallet/transactions?currency=IRR']) {
  const res=await fetch(base+path,{headers:{Authorization:'Bearer '+accessToken}})
  if (!res.ok) throw Error(path+' '+res.status)
  await res.json()
  console.log('Verified',path)
}
let paymentId
for (let i=0;i<2;i++) {
  const response=await fetch(base+'me/subscriptions/00000000-0000-4000-8000-000000000092/pay-with-wallet',{
    method:'POST',headers:{Authorization:'Bearer '+accessToken,'Idempotency-Key':'rehearsal-wallet-92'}
  })
  if (!response.ok) throw Error('Wallet attempt '+(i+1)+' HTTP '+response.status)
  const result=await response.json()
  const payment=result.payment
  if (!payment?.id || payment.status!=='succeeded' || payment.amountMinor!==5400 ||
      payment.currency!=='IRR' || payment.method!=='wallet' ||
      result.subscriptionId!=='00000000-0000-4000-8000-000000000092' ||
      result.subscriptionStatus!=='active' || !(Date.parse(result.expiresAt)>Date.parse(result.startsAt))) {
    throw Error('Invalid active wallet payment response')
  }
  if (i && payment.id!==paymentId) throw Error('Wallet retry returned a different payment')
  paymentId=payment.id
}
JS
test "$(sql current150 -c "SELECT balance_minor FROM wallet_accounts JOIN users ON users.id=user_id WHERE email='sample@example.invalid' AND currency='IRR'")" = 4600
sql current150 <<'SQL'
DO $$
DECLARE
  customer uuid;
  sub constant uuid := '00000000-0000-4000-8000-000000000092';
  paid uuid;
BEGIN
  SELECT id INTO STRICT customer FROM users WHERE email='sample@example.invalid';
  SELECT id INTO STRICT paid FROM payments WHERE user_id=customer AND subscription_id=sub
    AND method='wallet' AND status='succeeded' AND currency='IRR' AND amount_minor=5400
    AND idempotency_key='rehearsal-wallet-92';
  IF (SELECT count(*) FROM payments WHERE user_id=customer AND status='succeeded') <> 1
    OR (SELECT count(*) FROM wallet_transactions WHERE user_id=customer AND direction='debit') <> 1
    OR NOT EXISTS (SELECT FROM wallet_transactions WHERE user_id=customer AND payment_id=paid
      AND direction='debit' AND currency='IRR' AND amount_minor=5400 AND balance_after_minor=4600)
    OR (SELECT count(*) FROM user_subscriptions WHERE user_id=customer AND status='active') <> 1
    OR NOT EXISTS (SELECT FROM user_subscriptions WHERE id=sub AND user_id=customer AND status='active')
  THEN RAISE EXCEPTION 'Unexpected wallet retry outcome'; END IF;
END $$;
SQL
echo 'Verified one debit, one successful payment and one active subscription after retry'
