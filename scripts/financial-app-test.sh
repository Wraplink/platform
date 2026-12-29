#!/usr/bin/env bash
# Called only by the lab runner, against independently restored disposable copies.
set -euo pipefail
set +x
umask 077
net=$1
envfile=$2
out=$3
[[ $net =~ ^wl-finance-lab-[a-f0-9]{16}-net$ && $(docker network inspect -f '{{.Internal}}' "$net") == true ]]
[[ ${WRAPLINK_DISCARD_LAB:-} == YES && ${WRAPLINK_ISOLATED_LAB:-} == YES ]]
api=
web=
cleanup() {
  if [[ $web ]]; then docker rm -fv "$web" >/dev/null; web=; fi
  if [[ $api ]]; then docker rm -fv "$api" >/dev/null; api=; fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM
config=$(realpath "$(dirname "$0")/../config/backend.yml")
password=$(sed -n 's/^POSTGRES_PASSWORD=//p' "$envfile")
[[ $password =~ ^[a-f0-9]{64}$ ]]
run=(docker run -d --pull never --network "$net" --log-driver none --read-only --tmpfs /tmp --cap-drop ALL)
pair() {
  local db=$1 backend frontend
  backend=$(docker image inspect "$2" -f '{{.Id}}')
  frontend=$(docker image inspect "$3" -f '{{.Id}}')
  printf '%s %s %s\n' "$db" "$backend" "$frontend" >>"$out/application-images.txt"
  printf 'DATABASE_URL=postgres://wraplink_rehearsal:%s@postgres:5432/%s?sslmode=disable\nJWT_SECRET=%s\n' "$password" "$db" "$(openssl rand -hex 48)" > "$envfile.app"
  api=$("${run[@]}" --network-alias backend --env-file "$envfile.app" -v "$config:/cfg:ro" \
    -e APP_ENV=development -e FRONTEND_URL=http://localhost:3000 -e SECURE_COOKIES=false \
    -e WRAPLINK_EMAIL_NOTIFICATIONS_ENABLED=false -e WRAPLINK_CRYPTO_ENABLED=false -e WRAPLINK_NETWORK_SESSIONS_ENABLED=false \
    -e SMTP_HOST= -e BTCPAY_API_KEY= -e BTCPAY_WEBHOOK_SECRET= "$backend" -config /cfg)
  web=$("${run[@]}" -e NODE_ENV=production -e HOSTNAME=0.0.0.0 -e PORT=3000 \
    -e NEXT_TELEMETRY_DISABLED=1 -e BACKEND_INTERNAL_URL=http://backend:7080 "$frontend")
  docker exec -i "$web" node - <<'JS'
(async () => {
  for (const path of ['http://backend:7080/health/live','/en','/fa','/api/v1/plans','/api/v1/payment-methods']) {
    let ok=false;
    for (let i=0;i<30 && !ok;i++) {
      try {
        const r=await fetch(new URL(path,'http://127.0.0.1:3000'),{signal:AbortSignal.timeout(3000), redirect:'error'});
        const text=await r.text();
        ok=r.ok && text.length>0;
        if (path.endsWith('payment-methods')) ok=ok && JSON.parse(text)?.methods?.crypto === false;
      } catch { ok=false; }
      if (!ok) await new Promise(resolve=>setTimeout(resolve,1000));
    }
    if (!ok) throw Error(path);
    console.log(path,'PASS');
  }
})();
JS
  cleanup
}
pair upgraded_copy "${CANDIDATE_BACKEND:?}" "${CANDIDATE_WEB:?}"
pair previous_on_upgraded "${PREVIOUS_BACKEND:?}" "${PREVIOUS_WEB:?}"
pair rollback_copy "${PREVIOUS_BACKEND:?}" "${PREVIOUS_WEB:?}"
