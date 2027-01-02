# Debian 13 isolated lifecycle acceptance

This active test changes administrative state. Only use a disposable staging installation. It is a client for an existing lab, not a deployment or seeding tool. The example is a topology specification. Never copy production credentials, databases, keys, volumes, host routes or DNS upstreams into this lab.

## Provision the fixture

Use a separate Debian 13 machine. Stage the reviewed Platform checkout and matching service trees under services/. Use a fresh PostgreSQL 17 database migrated to clean 152 with the Platform migrate service. Keep independent journals, keys and node IDs. Configure a staging-only private CA and an API ingress at 198.18.0.3:443 with that IP in its certificate SAN. Use the actual Admin API and a synthetic administrator with network_monitor, nodes_delete, proxy_view and proxy_update. Give the access token enough lifetime for the run, including recovery. Do not mount any production secrets.

Create a private bridge without uplinks. Attach the isolated service NICs to wl152br, or substitute the name of the existing isolated staging bridge. This example creates only the client side and an empty bridge. Never attach the host management NIC. Block forwarding from the bridge to all outside networks. The client must have no default route.

```bash
sudo apt-get update
sudo apt-get install -y python3 curl dnsutils iproute2 ca-certificates
sudo ip link add wl152br type bridge
sudo ip link set wl152br up
sudo ip netns add wl152
sudo ip link add wl152host type veth peer name wl152client
sudo ip link set wl152host master wl152br
sudo ip link set wl152host up
sudo ip link set wl152client netns wl152
sudo ip -n wl152 link set lo up
sudo ip -n wl152 addr add 198.18.0.2/24 dev wl152client
sudo ip -n wl152 link set wl152client up
printf '%s\n' synthetic-only | sudo tee /run/wraplink-stage-152 >/dev/null
```

Use scripts/stage-152.example.json for the exact ID, address and port triples. Put each pair in its own region or isolate its eligible pool so no third node can take the binding. Use spare capacity on both nodes, shared allocations, synchronized inventories, health probes and actual authenticated control polls. Use lab-only synthetic users, paid subscriptions, entitlements and source IP sessions for the client. Where HTTP and SOCKS require separate source identities, configure separate lab-only source NAT on their isolated paths and preserve each identity on both replicas. Do not share listeners across pairs.

* DNS must answer sni.lab.test on both controllers using the same client affinity. The active SNI address must be the only A answer. A disabled DNS controller must return SERVFAIL.
* Configure the SNI policy for sni.lab.test. Configure the proxies to reach origin.lab.test through a private resolver. Both names need a lab CA signed HTTPS origin. GET /echo/HEX must return the supplied HEX as plain text with status 200. Disable caching. Keep the origin separate from the nodes and inaccessible directly from the probe client.
* Configure independent Full Route TCP, UDP and combined policies with echo origins on the indicated ports. Use the actual routable frontend addresses for each agent. Echo the unmodified TCP bytes immediately without waiting for EOF and return each UDP payload intact.
* Configure session-only IP authorization for the HTTP CONNECT and plaintext SOCKS5 listeners. Register database endpoints and confirm both replacement listeners are ready. The target HTTPS request authenticates the origin with the lab CA.
* Start with A serving each route and proxy session, B eligible but unable to serve that same session. DNS is active on both. Both nodes must be capable of assuming ownership. Confirm the unique client IP is authorized for the synthetic entitlement. DNS, SNI, route and proxy traffic must pass through the real services. Do not substitute direct echo listeners on the advertised addresses.

## Run from Platform as a non-root operator

```bash
set -euo pipefail
umask 077
lab=$(mktemp -d)
cp scripts/stage-152.example.json "$lab/config.json"
install -m 600 /path/to/staging-only-ca.pem "$lab/lab-ca.pem"
read -rsp 'Synthetic staging admin access token: ' token
printf '%s' "$token" > "$lab/admin.token"
unset token
python3 -B scripts/test-stage-152.py
scripts/validate-node-lifecycle.py "$lab/config.json"
sudo ip netns exec wl152 runuser -u "$(id -un)" -- \
  "$PWD/scripts/validate-node-lifecycle.py" "$lab/config.json" --execute-isolated-stage \
  | tee "$lab/results.log"
```

Use only one operator and one config directory. Initial configuration validation makes no requests. The live invocation verifies real traffic before writing, disables the current owner, waits for acknowledgment and zero allocations, probes the replacement and rejects successful old-path traffic. It enables the original, checks readiness, verifies the replacement stays usable, then reverses the pair to prove recovery. Each transition can wait up to 150 seconds per convergence phase. Stop on any nonzero exit. Only a live exit 0 with the final all-probes marker counts. Keep logs free of credentials.

The driver attempts re-enablement in a finally block. After an interruption or API failure, inspect all node states, explicitly re-enable any affected lab nodes, verify acknowledgment and restore initial assignments before repeating. The test is for disposable fixtures only. A timeout is not proof of authorization revocation. Independently inspect obsolete tickets and audit events. This procedure covers IPv4 and new connections. Dual-stack, process restart, partition, long-lived stream, existing session identity and accounting reconciliation remain separate qualification gates.
