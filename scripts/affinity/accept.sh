#!/usr/bin/env bash
# Read-only checks. Run separately on each authorized client or operator host.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
printf 'utc=%s mode=%s isp=%s region=%s\n' "$(date -u +%FT%TZ)" "${1:?scenario}" "${ISP:?}" "${REGION:?}"
case "$1" in
  gaming|developer)
    : "${DNS1:?}" "${DNS2:?}" "${EDGE:?}" "${INVENTORY:?}"
    if [[ $1 == gaming ]]; then
      names=(www.youtube.com www.google.com i.ytimg.com "${VIDEO_HOST:?}" "${PSN_HOST:?}" "${FC_HOST:?}")
    else
      names=("${DEV_HOST:?}" "${DEV_RELATED:?}")
    fi
    python3 "$here/probe.py" --dns "$DNS1" "$DNS2" --inventory "$INVENTORY" \
      --expect "$EDGE" --names "${names[@]}" --after-ttl --https
    ;;
  proxy)
    for scheme in http https socks5h; do
      file="${PROXY_CONFIG_DIR:?}/$scheme.conf"
      [[ $(stat -c %a "$file") == 600 ]] || { echo "Expected private curl config" >&2; exit 1; }
      result=$(curl -q --config "$file" --noproxy '' --max-time 15 --fail --silent --show-error \
        --write-out '\n%{proxy_used}' "${EGRESS_URL:?}")
      body=${result%$'\n'*}
      [[ ${result##*$'\n'} == 1 && ${body%$'\n'} == "${EXPECTED_EGRESS:?}" ]] || { echo "$scheme proxy or egress mismatch" >&2; exit 1; }
      echo "$scheme verified"
    done
    ;;
  udp)
    python3 - "${ECHO_IP:?}" "${ECHO_PORT:?}" <<'PY'
import ipaddress, os, socket, sys
ip = ipaddress.ip_address(sys.argv[1])
with socket.socket(socket.AF_INET6 if ip.version == 6 else socket.AF_INET, socket.SOCK_DGRAM) as s:
    s.settimeout(5)
    s.connect((str(ip), int(sys.argv[2])))
    data = os.urandom(24)
    s.send(data)
    if s.recv(100) != data:
        raise SystemExit("UDP echo mismatch")
    print("UDP echo verified", ip)
PY
    ;;
  upstream)
    for rr in A AAAA; do
      dig -r @"${UPSTREAM:?}" "${DEV_HOST:?}" "$rr" +time=3 +tries=1 +noall +answer |
        awk -v rr="$rr" '$4==rr {print; found=1} END {exit !found}'
    done
    for family in -4 -6; do
      curl -q --noproxy '*' "$family" -fsS --max-time 15 "${EGRESS_URL:?}"
      echo
    done
    ;;
  health|drain|replacement|recovered|expired|revoked)
    export PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=5000'
    verdict=$(psql -XqAt -v ON_ERROR_STOP=1 "service=${READONLY_SERVICE:?}" \
      -v grant_id="${GRANT_ID:?}" -v edge="${EDGE:?}" -v phase="$1" -v switches="${SWITCHES:-0}" <<'SQL'
SELECT CASE
 WHEN :'phase'='revoked' THEN e.status='revoked' AND a.entitlement_id IS NULL
 WHEN :'phase'='expired' THEN NOT network_live(e.last_activity_at) AND (e.status='active' OR a.entitlement_id IS NULL)
 ELSE e.status='active' AND network_live(e.last_activity_at) AND a.agent_id=:'edge'
 AND a.switches=:'switches'::int AND h.status='online' AND h.sni_capacity>0
 AND h.diagnostics @> '{"sni_enabled":true}'::jsonb
 AND h.last_seen_at>now()-(p.edge_settings->>'timeout')::int * interval '1 second'
 AND (p.edge_settings->>'enabled')::boolean AND p.edge_settings->>'strategy'='session'
 AND (:'phase'<>'drain' OR (p.edge_settings->'draining') ? a.agent_id)
 AND (:'phase' NOT IN ('replacement','recovered') OR a.switches>0)
 END
 FROM network_entitlements e LEFT JOIN network_edge_affinity a ON a.entitlement_id=e.id
 LEFT JOIN network_agent_health h ON h.id=a.agent_id
 CROSS JOIN network_domain_policy_revision p
 WHERE p.singleton AND e.id=:'grant_id'::uuid;
SQL
)
    [[ $verdict == t ]] || { echo "Unexpected or missing grant state for $1" >&2; exit 1; }
    echo "$1 verified"
    ;;
  *) echo 'Expected gaming, developer, proxy, udp, upstream, health, drain, replacement, recovered, expired or revoked' >&2; exit 2 ;;
esac
