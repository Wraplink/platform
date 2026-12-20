import base64
import hashlib
import hmac
import http.client
import http.server
import json
import os
import pathlib
import socket
import socketserver
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor


edge_mode = os.getenv("WRAPLINK_LAB_EDGE_MODE", "")
if edge_mode not in ("", "gaming", "developer"):
    raise ValueError("expected gaming or developer")
ipv6 = os.getenv("WRAPLINK_LAB_IPV6") == "true"
if ipv6 and not edge_mode:
    raise ValueError("IPv6 requires a Gaming or Developer run")
client_ip, edge_ip, origin_ip = ("fd42:18::2", "fd42:18::1", "fd42:19::2") if ipv6 else ("198.18.0.2", "198.18.0.1", "198.19.0.2")
sni_ip, direct_ip = ("2001:db8:18::3","fd42:18::4") if ipv6 else ("198.18.0.3","198.18.0.4")
def host(address):
    return f"[{address}]" if ipv6 else address
edge_host = f"[{edge_ip}]" if ipv6 else edge_ip
origin_host = f"[{origin_ip}]" if ipv6 else origin_ip
prefix_len, addr_flags = (64, " nodad") if ipv6 else (24, "")
lab_binaries = pathlib.Path(os.environ["WRAPLINK_LAB_BIN_DIR"]).resolve()
database_url = os.environ["WRAPLINK_LAB_DATABASE_URL"]
database = urllib.parse.urlsplit(database_url)
if database.hostname != "127.0.0.1" or database.path != "/wraplink_combined_lab":
    raise ValueError("the lab requires a dedicated loopback PostgreSQL database named wraplink_combined_lab")
db_user = urllib.parse.unquote(database.username or "")
db_container = os.environ["WRAPLINK_LAB_DB_CONTAINER"]
lab_image = os.environ.get("WRAPLINK_LAB_IMAGE", "wraplink-quota-lab:local")
network_name = "wraplink-combined-lab"
network = json.loads(subprocess.check_output(["docker", "network", "inspect", network_name]))[0]
if not network["Internal"] or network["Containers"] or network["IPAM"]["Config"][0]["Subnet"] != "11.77.42.0/28":
    raise ValueError("the lab requires an empty internal 11.77.42.0/28 Docker network")
fixture = os.getenv("WRAPLINK_LAB_IP_FIXTURE")

root=pathlib.Path(tempfile.mkdtemp(prefix="wraplink-real-e2e-"))
jwt_key=uuid.uuid4().hex*2
node_secret=uuid.uuid4().hex*2
control=uuid.uuid4().hex*2
node="proxy-e2e-"+uuid.uuid4().hex[:8]
second_node=node+"-second"
second_secret=uuid.uuid4().hex*2
def sql(statement):
    return subprocess.check_output(["docker","exec","-i",db_container,"psql","-XAt","-v","ON_ERROR_STOP=1","-U",db_user,"-d","wraplink_combined_lab"],input=statement,text=True).strip().splitlines()[0]
def free():
    with socket.socket() as s:
        s.bind(("127.0.0.1",0))
        return s.getsockname()[1]
def token(user,sid):
    def enc(v): return base64.urlsafe_b64encode(v).rstrip(b"=")
    now=int(time.time())
    unsigned=enc(b'{"alg":"HS256","typ":"JWT"}')+b"."+enc(json.dumps(dict(uid=user,sid=sid,sub=user,iss="wraplink-api",aud=["wraplink-web"],exp=now+1800,iat=now,nbf=now,jti=str(uuid.uuid4()))).encode())
    return (unsigned+b"."+enc(hmac.digest(jwt_key.encode(),unsigned,"sha256"))).decode()
user,admin,plan,sub,user_sid,admin_sid=[str(uuid.uuid4()) for _ in range(6)]
backend_port,socks_port,https_port,health_port=[free() for _ in range(4)]
block_proxy_settlement = threading.Event()
proxy_settlement_rejected = threading.Event()
subprocess.run(["openssl","req","-x509","-newkey","rsa:2048","-nodes","-days","1","-subj","/CN=localhost","-addext","subjectAltName=DNS:localhost,IP:127.0.0.1,IP:11.77.42.1","-addext","basicConstraints=critical,CA:FALSE","-out",str(root/"cert"),"-keyout",str(root/"key")],check=True,capture_output=True)
tls=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
tls.load_cert_chain(root/"cert",root/"key")
trust=ssl.create_default_context(cafile=str(root/"cert"))
class TLSBackend(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def proxied(self):
        if self.path == "/api/v1/internal/network/proxy/usage/settle" and block_proxy_settlement.is_set():
            proxy_settlement_rejected.set()
            self.send_error(503, "test settlement outage")
            return
        c=http.client.HTTPConnection("127.0.0.1",backend_port,timeout=8)
        try:
            n=int(self.headers.get("Content-Length","0"))
            c.request(self.command,self.path,self.rfile.read(n) if n else None,dict(self.headers))
            res=c.getresponse()
            self.send_response(res.status)
            self.send_header("Content-Type",res.getheader("Content-Type","application/json"))
            self.end_headers(); self.wfile.write(res.read())
        finally: c.close()
    do_GET=do_POST=do_DELETE=proxied
class DNS(socketserver.BaseRequestHandler):
    def handle(self):
        data,sock=self.request
        end=12
        while data[end]!=0: end+=data[end]+1
        question=data[12:end+5]; qtype=struct.unpack("!H",question[-4:-2])[0]
        address = {b"\x04echo\x04test\x00": "11.77.42.2",
                   b"\x04http\x04test\x00": "11.77.42.6"}.get(question[:-4])
        if address is None: return
        answer=(b"\xc0\x0c"+struct.pack("!HHIH",1,1,1,4)+socket.inet_aton(address)) if qtype==1 else b""
        sock.sendto(data[:2]+struct.pack("!HHHHH",0x8180,1,bool(answer),0,0)+question+answer,self.client_address)

gateway=http.server.ThreadingHTTPServer(("11.77.42.1",0),TLSBackend)
gateway.socket=tls.wrap_socket(gateway.socket,server_side=True)
dns=socketserver.UDPServer(("127.0.0.1",0),DNS)
for srv in (gateway,dns): threading.Thread(target=srv.serve_forever,daemon=True).start()
def req(path,auth=None,body=None):
    headers={"Authorization":"Bearer "+auth} if auth else {}
    if body is not None: headers["Content-Type"]="application/json"
    r=urllib.request.Request(f"http://127.0.0.1:{backend_port}"+path,json.dumps(body).encode() if body is not None else None,headers)
    with urllib.request.urlopen(r,timeout=4) as res:
        data=res.read()
        return json.loads(data) if data else None
def wait(check, timeout=25):
    deadline=time.monotonic()+timeout
    while time.monotonic()<deadline:
        try:
            result=check()
            if result: return result
        except (OSError,ValueError): pass
        time.sleep(.15)
    raise RuntimeError("condition timed out")
processes=[]
containers=[]
compose_stage=None
try:
    sql(f"""INSERT INTO users(id,email,full_name,account_status,email_verified) VALUES ('{user}','{user}@example.invalid','E2E User','active',true),('{admin}','{admin}@example.invalid','E2E Admin','active',true);
    INSERT INTO admin_section_permissions(user_id,permission) VALUES ('{admin}','network_monitor'),('{admin}','network_manage');
    INSERT INTO user_sessions(id,user_id,refresh_token_hash,ip_address,user_agent,expires_at,family_id) VALUES ('{user_sid}','{user}','{user}','127.0.0.1','e2e',now()+interval '1 hour','{user_sid}'),('{admin_sid}','{admin}','{admin}','127.0.0.1','e2e',now()+interval '1 hour','{admin_sid}');
    INSERT INTO plans(id,code,name,price_minor,currency,duration_days,data_limit_bytes,unlimited_bandwidth) VALUES ('{plan}','e2e-{plan}','E2E Unlimited',0,'USD',1,0,true);
    INSERT INTO user_subscriptions(id,user_id,plan_id,plan_code,plan_name,price_minor,currency,duration_days,data_limit_bytes,status,starts_at,expires_at,unlimited_bandwidth) VALUES ('{sub}','{user}','{plan}','e2e-{plan}','E2E Unlimited',0,'USD',1,0,'active',now()-interval '1 minute',now()+interval '1 hour',true);""")
    config=(pathlib.Path(__file__).resolve().parents[2] / "config/backend.yml").read_text().replace('host: 0.0.0.0','host: 127.0.0.1').replace('port: "7080"',f'port: "{backend_port}"')
    (root/"config.yml").write_text(config)
    env=os.environ | dict(APP_ENV="development",FRONTEND_URL="http://localhost:3000",DATABASE_URL=database_url,JWT_SECRET=jwt_key,SECURE_COOKIES="false",NETWORK_CONTROL_SYNC_KEY=control,NETWORK_USAGE_INGEST_KEY=control,WRAPLINK_PROXY_ENABLED="true",WRAPLINK_NETWORK_SESSIONS_ENABLED="true",WRAPLINK_PROXY_NODE_TOKENS=json.dumps({node:node_secret,second_node:second_secret}))
    env["WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA"]="false"
    env["WRAPLINK_SHARED_ALLOCATIONS_ENABLED"]="true"
    if edge_mode:
        env["WRAPLINK_PROXY_ENABLED"]="false"
        sql(f"INSERT INTO user_connection_modes(user_id,mode) VALUES ('{user}','{edge_mode}') ON CONFLICT (user_id) DO UPDATE SET mode=excluded.mode")
    if ipv6:
        env["WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA"]="true"
    backend_env=env.copy()
    processes.append(subprocess.Popen([str(lab_binaries / "backend"),"-config",str(root/"config.yml")],env=env,stdout=(root/"backend.log").open("w"),stderr=subprocess.STDOUT))
    wait(lambda:req("/health/live"))
    credentials=None if edge_mode else req("/api/v1/me/proxy/credentials",token(user,user_sid),{})
    env=os.environ | dict(NO_PROXY="127.0.0.1,11.77.42.1",no_proxy="127.0.0.1,11.77.42.1",EDGE_PROXY_NODE_ID=node,EDGE_PROXY_REGION="isolated",EDGE_PROXY_AUTH_TOKEN=node_secret,EDGE_PROXY_NETWORK_CONTROL_KEY=control,EDGE_PROXY_BACKEND_URL=f"https://11.77.42.1:{gateway.server_port}",EDGE_PROXY_USAGE_SPOOL_DIR=str(root/"spool"),EDGE_PROXY_DNS_ADDRESS=f"127.0.0.1:{dns.server_address[1]}",EDGE_PROXY_SOCKS_LISTEN=f"127.0.0.1:{socks_port}",EDGE_PROXY_HTTP_LISTEN=f"127.0.0.1:{https_port}",EDGE_PROXY_HEALTH_LISTEN=f"127.0.0.1:{health_port}",SSL_CERT_FILE=str(root/"cert"),EDGE_PROXY_TLS_CERT_FILE=str(root/"cert"),EDGE_PROXY_TLS_KEY_FILE=str(root/"key"))
    plain_socks5 = os.getenv("WRAPLINK_LAB_PLAIN_SOCKS5") == "true"
    if not edge_mode:
        plain_http_port = free()
        env.update(EDGE_PROXY_HTTP_ENABLED="true", EDGE_PROXY_IP_AUTH_ENABLED="true",
                   EDGE_PROXY_HTTP_CREDENTIALS_ENABLED="true", EDGE_PROXY_HTTP_PORT=str(plain_http_port))
    if plain_socks5:
        udp_port = free()
        env.update(EDGE_PROXY_SOCKS5_ENABLED="true", EDGE_PROXY_IP_AUTH_ENABLED="true",
                   EDGE_PROXY_SOCKS5_CREDENTIALS_ENABLED="true", EDGE_PROXY_SOCKS5_PORT=str(free()),
                   EDGE_PROXY_SOCKS5_UDP_ENABLED="true", EDGE_PROXY_SOCKS5_UDP_ADVERTISE="127.0.0.1",
                   EDGE_PROXY_SOCKS5_UDP_PORTS=f"{udp_port}-{udp_port}")

    os.chmod(root, 0o755)
    limit=13*1024*1024
    allocation,entitlement=[str(uuid.uuid4()) for _ in range(2)]
    route_agent="combined-route-"+uuid.uuid4().hex[:8]
    sni_agent="combined-sni-"+uuid.uuid4().hex[:8]
    route_token,sni_token=[uuid.uuid4().hex*2 for _ in range(2)]
    sql(f"""UPDATE user_subscriptions SET unlimited_bandwidth=false,data_limit_bytes={limit} WHERE id='{sub}';
      INSERT INTO network_entitlements(id,user_id,subscription_id,client_ip,status,activated_at,last_activity_at)
      VALUES ('{entitlement}','{user}','{sub}','{client_ip}','active',now(),now());
      INSERT INTO network_agent_health(id,region,route_capacity,sni_capacity,status,last_seen_at)
      VALUES ('{route_agent}','isolated',1,0,'online',now()),('{sni_agent}','isolated',0,1,'online',now());
      INSERT INTO network_session_agent_credentials(agent_id,token_sha256,enabled) VALUES
      ('{route_agent}',decode('{hashlib.sha256(route_token.encode()).hexdigest()}','hex'),true),
      ('{sni_agent}',decode('{hashlib.sha256(sni_token.encode()).hexdigest()}','hex'),true);
      BEGIN;
      INSERT INTO network_domain_policies(domain,mode,route) VALUES('{route_agent}.test','route','{{"protocol":"tcp_udp","destination_ip":"{origin_ip}","destination_port_start":47891,"destination_port_end":47891}}');
      INSERT INTO network_route_agent_ips(agent_id,public_ip,last_seen_at) VALUES('{route_agent}','{edge_ip}',now());
      INSERT INTO network_route_assignments(domain,agent_ip_id,destination_ip,protocol,state,generation,destination_port_start,destination_port_end)
      SELECT '{route_agent}.test',id,'{origin_ip}','tcp_udp','active',1,47891,47891 FROM network_route_agent_ips WHERE agent_id='{route_agent}';
      INSERT INTO network_allocations(id,domain,type,state,agent_id,address,generation,destination_ip,protocol,revision,expires_at,destination_port_start,destination_port_end)
      VALUES('{allocation}','{route_agent}.test','route','active','{route_agent}','{edge_ip}',1,'{origin_ip}','tcp_udp',0,now()+interval '10 minutes',47891,47891);
      COMMIT;""")
    if edge_mode:
        sql(f"""INSERT INTO network_domain_policies(domain,mode,connection_modes) VALUES
            ('echo.test','hijack',ARRAY['developer']),('direct.test','normal','{{}}');
            INSERT INTO network_allocations(id,domain,type,state,agent_id,address,sni,revision,expires_at)
            VALUES('{uuid.uuid4()}','echo.test','sni','active','{sni_agent}','{sni_ip}','echo.test',0,now()+interval '10 minutes');""")
        dns_seeded=True
    def docker(*args, **kwargs):
        return subprocess.check_output(["docker",*args], text=True, **kwargs)
    def start_container(name, ip, args, caps=False, node_env=None):
        opts=["run","-d","--name",name,"--network",network_name,"--ip",ip,
            "-v",f"{root}:/lab","-v",f"{lab_binaries / 'probe'}:/probe:ro",
            "-v",f"{lab_binaries / 'quota-node.test'}:/kernel-test:ro"]
        if edge_mode:
            opts += ["-v",f"{lab_binaries / 'quota-dns'}:/quota-dns:ro"]
        if fixture:
            opts += ["-v", f"{fixture}:/fixture:ro"]
        if caps:
            opts+=["--cap-add","NET_ADMIN","--cap-add","SYS_ADMIN","--sysctl","net.ipv4.ip_forward=1"]
            if os.getenv("WRAPLINK_LAB_UNCONFINED_APPARMOR") == "true":
                opts += ["--security-opt", "apparmor=unconfined"]
        if caps and ipv6:
            opts += ["--sysctl","net.ipv6.conf.all.disable_ipv6=0","--sysctl","net.ipv6.conf.default.disable_ipv6=0","--sysctl","net.ipv6.conf.all.forwarding=1"]
        with tempfile.NamedTemporaryFile(mode="w") as env_file:
            for key, value in (node_env or {}).items():
                env_file.write(f"{key}={value}\n")
            env_file.flush()
            docker(*opts, "--env-file", env_file.name, "-e", "NO_PROXY=11.77.42.1", "-e", "no_proxy=11.77.42.1", "--entrypoint", args[0], lab_image, *args[1:])
        containers.append(name)
    prefix="wraplink-combined-"+uuid.uuid4().hex[:5]
    proxy_origin,sni_origin,route_name,sni_name=[prefix+"-"+x for x in ("origin-proxy","origin-sni","route","sni")]
    start_container(proxy_origin,"11.77.42.2",["/probe","sink",":7543"])
    if not edge_mode:
        http_origin = prefix + "-origin-http"
        start_container(http_origin,"11.77.42.6",["/probe","http-origin",":7543"])
        if plain_socks5:
            docker("exec","-d",proxy_origin,"sh","-c","/probe udp-echo :7543 > /lab/proxy-udp.log 2>&1")
    start_container(sni_origin,"11.77.42.5",["/probe","echo" if edge_mode else "sink",":443"])
    common={
        "WRAPLINK_LIVE_QUOTA_MODE":edge_mode, "WRAPLINK_LIVE_QUOTA_IPV6":str(ipv6).lower(),
        "PATH":"/fixture/bin:/usr/sbin:/usr/bin:/sbin:/bin","SSL_CERT_FILE":"/lab/cert",
        "WRAPLINK_LIVE_QUOTA_WORK":"/lab","WRAPLINK_LIVE_QUOTA_BACKEND":f"https://11.77.42.1:{gateway.server_port}",
        "WRAPLINK_LIVE_QUOTA_SUBSCRIPTION":sub,"WRAPLINK_LIVE_QUOTA_ENTITLEMENT":entitlement,
        "WRAPLINK_LIVE_QUOTA_ALLOCATION":allocation,"WRAPLINK_LIVE_QUOTA_SNI_CLIENT":client_ip,
        "WRAPLINK_LIVE_QUOTA_ORIGIN":"11.77.42.5:443",
    }
    for role,container,ip,agent,agent_token in (
        ("route",route_name,"11.77.42.3",route_agent,route_token),
        ("sni",sni_name,"11.77.42.4",sni_agent,sni_token),
    ):
        node_env=common | dict(WRAPLINK_LIVE_QUOTA_ROLE=role, WRAPLINK_LIVE_QUOTA_AGENT=agent, WRAPLINK_LIVE_QUOTA_TOKEN=agent_token)
        if role=="sni":
            node_env["WRAPLINK_LIVE_QUOTA_DEFER_SNI"]="true"
            if edge_mode:
                node_env.update(LAB_CONTROL=control,LAB_DNS=edge_ip,LAB_DIRECT=direct_ip)
        elif not ipv6:
            node_env["WRAPLINK_LIVE_QUOTA_LEGACY_KEY"]=control
        pre=("ip netns add usage-client && ip link add sni-host type veth peer name sni-peer && "
             f"ip link set sni-peer netns usage-client && ip addr add {edge_ip}/{prefix_len} dev sni-host{addr_flags} && "
             f"ip link set sni-host up && ip -n usage-client addr add {client_ip}/{prefix_len} dev sni-peer{addr_flags} && "
             "ip -n usage-client link set sni-peer up && ") if role=="sni" else ""
        start_container(container,ip,["/bin/sh","-c",pre+f"/kernel-test -test.run '^TestLiveSharedQuotaNode$' -test.v & echo $! > /lab/{role}.pid; wait $!; exec /bin/busybox sleep 120"],True,node_env)
    def ready(name):
        marker=root/(name+".ready")
        return marker.exists()
    legacy = 0
    if not ipv6:
        wait(lambda:(root/"legacy.drained").exists())
        legacy=int(sql(f"SELECT used_bytes FROM user_subscriptions WHERE id='{sub}'"))
        assert legacy==66,legacy
        baseline_backend=processes.pop()
        baseline_backend.terminate()
        baseline_backend.wait(timeout=10)
        backend_env["WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA"]="true"
        processes.append(subprocess.Popen([str(lab_binaries / "backend"),"-config",str(root/"config.yml")],env=backend_env,stdout=(root/"backend-strict.log").open("w"),stderr=subprocess.STDOUT))
        wait(lambda:req("/health/live"))
    legacy_poll = urllib.request.Request(
        f"http://127.0.0.1:{backend_port}/api/v1/internal/network/allocations/poll",
        b'{"route_available":1}',
        headers={"Content-Type": "application/json", "Authorization": "Bearer " + route_token,
                 "X-Network-Agent-ID": route_agent},
    )
    try:
        urllib.request.urlopen(legacy_poll, timeout=5)
    except urllib.error.HTTPError as error:
        assert error.code == 426, error.code
    else:
        raise AssertionError("strict Backend accepted a legacy allocation poll")
    (root/"strict").touch()
    if not ipv6: print("Legacy route carried real UDP, flushed one 66-byte report, and dropped a follow-up probe before enabling strict Backend.")
    wait(lambda:ready("route") and ready("sni"))
    docker("exec","-d",route_name,"sh","-c",f"ip netns exec usage-origin /probe route-origin {origin_host}:47891 > /lab/route-origin.log 2>&1")
    if not edge_mode:
        second_socks,second_https,second_health=[free() for _ in range(3)]
        second_env=env | dict(EDGE_PROXY_NODE_ID=second_node, EDGE_PROXY_AUTH_TOKEN=second_secret, EDGE_PROXY_USAGE_SPOOL_DIR=str(root/"spool-second"), EDGE_PROXY_SOCKS_LISTEN=f"127.0.0.1:{second_socks}", EDGE_PROXY_HTTP_LISTEN=f"127.0.0.1:{second_https}", EDGE_PROXY_HEALTH_LISTEN=f"127.0.0.1:{second_health}")
        second_env.pop("EDGE_PROXY_SOCKS5_ENABLED", None)
        second_env.pop("EDGE_PROXY_SOCKS5_UDP_ENABLED", None)
        second_env.pop("EDGE_PROXY_SOCKS5_PORT", None)
        second_env.pop("EDGE_PROXY_HTTP_ENABLED", None)

        current_image = os.getenv("WRAPLINK_LAB_COMPOSE_CURRENT_IMAGE")
        rollback_image = os.getenv("WRAPLINK_LAB_COMPOSE_ROLLBACK_IMAGE")
        if bool(current_image) != bool(rollback_image):
            raise ValueError("the Compose stage requires both image references")
        primary_proxy = subprocess.Popen([str(lab_binaries / "edge-proxy")], env=env,
                                         stdout=(root/"edge-socks.log").open("w"), stderr=subprocess.STDOUT)
        processes.append(primary_proxy)
        if current_image:
            tls_dir = root / "compose-tls"
            tls_dir.mkdir()
            tls_dir.chmod(0o755)
            for original, filename in (("cert", "fullchain.pem"), ("key", "privkey.pem")):
                path = tls_dir / filename
                path.write_bytes((root / original).read_bytes())
                path.chmod(0o644)
            proxy_env_path = root / "compose-proxy.env"
            with os.fdopen(os.open(proxy_env_path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w") as env_file:
                env_file.writelines(f"{key}={value}\n" for key, value in second_env.items() if key.startswith("EDGE_PROXY_"))
            override = root / "compose.override.yml"
            override.write_text(f"""services:
      edge-proxy:
        network_mode: host
        ports: !reset []
        environment:
          EDGE_PROXY_SOCKS_LISTEN: 127.0.0.1:{second_socks}
          EDGE_PROXY_HTTP_LISTEN: 127.0.0.1:{second_https}
          EDGE_PROXY_HEALTH_LISTEN: 127.0.0.1:{second_health}
          SSL_CERT_FILE: /run/proxy-tls/fullchain.pem
          NO_PROXY: 11.77.42.1,127.0.0.1
          no_proxy: 11.77.42.1,127.0.0.1
    """)
            compose_stage = [
                "docker", "compose", "-p", prefix, "-f",
                str(pathlib.Path(__file__).resolve().parents[2] / "compose.proxy.yml"), "-f", str(override),
            ]
            compose_env = os.environ | dict(
                EDGE_PROXY_IMAGE=current_image, EDGE_PROXY_ENV_FILE=str(proxy_env_path),
                EDGE_PROXY_TLS_DIR=str(tls_dir),
            )
            subprocess.run(compose_stage+["up","-d","--no-build"], env=compose_env, check=True)
        else:
            second_proxy = subprocess.Popen([str(lab_binaries / "edge-proxy")], env=second_env,
                                            stdout=(root/"edge-http.log").open("w"), stderr=subprocess.STDOUT)
            processes.append(second_proxy)
        for port in (health_port, second_health):
            wait(lambda: urllib.request.urlopen(f"http://127.0.0.1:{port}/health/ready",timeout=1).status==204)
    hello=ssl.MemoryBIO()
    tls_probe=ssl.create_default_context().wrap_bio(ssl.MemoryBIO(),hello,server_hostname="echo.test")
    try:
        tls_probe.do_handshake()
    except ssl.SSLWantReadError:
        (root/"client-hello").write_bytes(hello.read())
        (root/"client-hello").chmod(0o644)
    sni_target=edge_host
    route_target=edge_host
    if edge_mode:
        for ip in (sni_ip,direct_ip):
            docker("exec",sni_name,"ip","addr","add",f"{ip}/{prefix_len}","dev","sni-host",*addr_flags.split())
        if ipv6:
            docker("exec",sni_name,"ip","-n","usage-client","-6","route","add",sni_ip+"/128","via",edge_ip)
        docker("exec","-d",sni_name,"sh","-c","/quota-dns >/lab/dns.log 2>&1")
        docker("exec","-d",sni_name,"/probe","echo",host(direct_ip)+":9443")
        wait(lambda:ready("dns"))
        def resolve(name):
            return docker("exec",sni_name,"ip","netns","exec","usage-client","/quota-dns",name).strip()
        assert resolve("direct.test")==direct_ip
        assert resolve(route_agent+".test")==edge_ip
        if edge_mode=="gaming":
            # Only the disposable loopback lab database is used here.
            assert resolve("echo.test")==direct_ip
            sql("UPDATE network_domain_policy_revision SET gaming_dns_strategy='hijack_all',revision=revision+1 WHERE singleton")
            (root/"refresh-policy").touch()
            wait(lambda:ready("strategy"))
            assert resolve("direct.test")==direct_ip
        resolved=resolve("echo.test")
        assert resolved==sni_ip, resolved
        sni_target=host(resolved)
        routed=resolve(route_agent+".test")
        assert routed==edge_ip,routed
        route_target=host(routed)
        # Direct DNS must reach the echo server without opening a new hold.
        before=sql(f"SELECT count(*) FROM proxy_usage_reservations WHERE subscription_id='{sub}'")
        docker("exec",sni_name,"ip","netns","exec","usage-client","/probe","sni",host(resolve("direct.test"))+":9443","/lab/client-hello","echo")
        assert sql(f"SELECT count(*) FROM proxy_usage_reservations WHERE subscription_id='{sub}'")==before
        assert int(sql(f"SELECT used_bytes FROM user_subscriptions WHERE id='{sub}'"))==legacy
        print("DNS Control snapshots, policy-based SNI and Normal bypass verified",edge_mode)
    activity_query=f"SELECT extract(epoch from last_activity_at) FROM network_entitlements WHERE id='{entitlement}'"
    activity_before=float(sql(activity_query))
    start=threading.Barrier(3 if edge_mode else 5)
    http_total = 0
    proxy_udp_total = 0
    def socks_password(conn, reader):
        conn.sendall(b"\x05\x01\x02"); assert reader.read(2)==b"\x05\x02"
        conn.sendall(b"\x01"+bytes([len(u)])+u+bytes([len(p)])+p); assert reader.read(2)==b"\x01\x00"

    if not edge_mode:
        u=credentials["username"].encode()
        p=credentials["password"].encode()
        basic=base64.b64encode(u+b":"+p).decode()
        target = "http.test:7543"
        http_upload = b"meter this HTTP request"
        sql(f"UPDATE user_subscriptions SET unlimited_bandwidth=true,data_limit_bytes=0 WHERE id='{sub}'")
        block_proxy_settlement.set()
        with socket.create_connection(("127.0.0.1", plain_http_port), timeout=10) as conn:
            conn.sendall((f"POST http://{target}/accounting HTTP/1.1\r\nHost: {target}\r\n"
                          f"Proxy-Authorization: Basic {basic}\r\nContent-Length: {len(http_upload)}\r\n\r\n").encode()
                         + http_upload)
            with conn.makefile("rb") as reader:
                wire_response = reader.read()
        headers, _, body = wire_response.partition(b"\r\n\r\n")
        assert headers.startswith(b"HTTP/1.1 200 ") and body == b"meter this HTTP response", wire_response
        http_log = docker("logs", http_origin).strip()
        assert http_log.startswith("http_received="), http_log
        http_received = int(http_log.removeprefix("http_received="))
        http_total = http_received + len(wire_response)
        proxy_counters = f"""SELECT coalesce(sum(upload_bytes),0)::text || ':' || coalesce(sum(download_bytes),0)::text
            FROM traffic_usage_reports WHERE subscription_id='{sub}' AND source='proxy'"""
        assert proxy_settlement_rejected.wait(10)
        assert list((root/"spool").glob("*.json")), "completed usage was not durably queued"
        assert sql(proxy_counters) == "0:0"
        primary_proxy.kill()
        primary_proxy.wait(timeout=10)
        block_proxy_settlement.clear()
        processes.append(subprocess.Popen([str(lab_binaries / "edge-proxy")], env=env,
                                          stdout=(root/"edge-socks-restart.log").open("w"), stderr=subprocess.STDOUT))
        wait(lambda:urllib.request.urlopen(f"http://127.0.0.1:{health_port}/health/ready",timeout=1).status==204)
        wait(lambda:sql(proxy_counters) == f"{http_received}:{len(wire_response)}")
        wait(lambda:not list((root/"spool").glob("*.json")))
        usage = req("/api/v1/me/usage?days=2", token(user, user_sid))
        assert usage["unlimitedBandwidth"] and usage["usedBytes"] == legacy + http_total
        sql(f"UPDATE user_subscriptions SET unlimited_bandwidth=false,data_limit_bytes={limit} WHERE id='{sub}'")
        print(f"Plain HTTP settled {http_received} upload bytes and {len(wire_response)} download bytes after outage and Proxy restart.")
        if plain_socks5:
            payload = b"meter this SOCKS5 datagram"
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as packet, socket.create_connection(
                ("127.0.0.1", int(env["EDGE_PROXY_SOCKS5_PORT"])), timeout=10
            ) as conn, conn.makefile("rb") as reader:
                packet.bind(("127.0.0.1", 0))
                packet.settimeout(10)
                socks_password(conn, reader)
                conn.sendall(b"\x05\x03\x00\x01\x7f\x00\x00\x01" + struct.pack("!H", packet.getsockname()[1]))
                relay = reader.read(10)
                assert relay[:8] == b"\x05\x00\x00\x01\x7f\x00\x00\x01", relay
                packet.connect(("127.0.0.1", struct.unpack("!H", relay[8:])[0]))
                packet.send(b"\x00\x00\x00\x03\x09echo.test" + struct.pack("!H", 7543) + payload)
                reply = packet.recv(2048)
                assert reply == b"\x00\x00\x00\x01" + socket.inet_aton("11.77.42.2") + struct.pack("!H", 7543) + payload
            assert (root/"proxy-udp.log").read_text().strip() == f"udp_received={len(payload)}"
            wait(lambda:sql(proxy_counters) == f"{http_received + len(payload)}:{len(wire_response) + len(payload)}")
            proxy_udp_total = 2 * len(payload)
            print(f"SOCKS5 UDP delivered and settled {len(payload)} payload bytes in each direction.")
    def tunnel(protocol):
        plaintext = protocol == "socks" and plain_socks5
        port = int(env["EDGE_PROXY_SOCKS5_PORT"]) if plaintext else socks_port if protocol == "socks" else second_https
        sock = socket.create_connection(("127.0.0.1", port), timeout=10)
        with sock if plaintext else trust.wrap_socket(sock, server_hostname="localhost") as conn:
            reader=conn.makefile("rb")
            if protocol=="socks":
                socks_password(conn, reader)
                conn.sendall(b"\x05\x01\x00\x03\x09echo.test"+struct.pack("!H",7543)); assert reader.read(10)[1]==0
            else:
                conn.sendall(("CONNECT echo.test:7543 HTTP/1.1\r\nHost: echo.test:7543\r\nProxy-Authorization: Basic "+basic+"\r\n\r\n").encode())
                assert b" 200 " in reader.readline()
                while reader.readline()!=b"\r\n": pass
            start.wait(timeout=10)
            time.sleep(.25)
            try:
                for _ in range(128):
                    conn.sendall(b"x"*65536)
            except OSError:
                pass
    def direct(role, target, *other):
        start.wait(timeout=10)
        if role=="tcp": time.sleep(.05)
        try:
            docker("exec",sni_name if role=="sni" else route_name,"ip","netns","exec","usage-client","/probe",role,target,*other,stderr=subprocess.STDOUT)
        except subprocess.CalledProcessError as error:
            raise RuntimeError(f"{role} probe: {error.output}") from None
    with ThreadPoolExecutor(max_workers=5) as pool:
        futures=[
            pool.submit(direct,"tcp",f"{route_target}:47891"),pool.submit(direct,"udp",f"{route_target}:47891"),
            pool.submit(direct,"sni",f"{sni_target}:8443","/lab/client-hello","echo" if edge_mode else "sink")]
        if not edge_mode:
            futures.extend([pool.submit(tunnel,"socks"),pool.submit(tunnel,"connect")])
        for job in futures: job.result()
    for container,role,recovery in ((route_name,"route","recover"),(sni_name,"sni","recover-sni")):
        pid=(root/(role+".pid")).read_text().strip()
        docker("exec",container,"sh","-c","kill -KILL "+pid)
        docker("exec","-e","WRAPLINK_LIVE_QUOTA_ROLE="+recovery,container,"/kernel-test","-test.run","^TestLiveSharedQuotaNode$","-test.v")
    assert not list((root/"route").glob(".route-allowance-*"))
    assert not list((root/"sni").glob(".sni-allowance-*"))
    received=lambda log,tag: sum(int(line.split("=")[-1]) for line in log.splitlines() if line.startswith(tag+"="))
    proxy_log = docker("logs", proxy_origin)
    proxy_flows = [int(line.split("=")[-1]) for line in proxy_log.splitlines() if line.startswith("tcp_received=")]
    assert (not proxy_flows if edge_mode else len(proxy_flows) == 2 and min(proxy_flows) > 0), proxy_flows
    px = sum(proxy_flows)
    sn=received(docker("logs",sni_origin),"tcp_received")
    route_log=(root/"route-origin.log").read_text()
    tcp=received(route_log,"tcp_received")
    udp=received(route_log,"udp_received")
    rt=int((root/"route.bytes").read_text())
    reply=sn if edge_mode else 0
    actual=px+http_total+proxy_udp_total+sn+reply+rt+legacy
    settled=int(sql(f"SELECT used_bytes FROM user_subscriptions WHERE id='{sub}'"))
    print(f"Proxy TCP={px}, HTTP={http_total}, SOCKS5 UDP={proxy_udp_total}, SNI origin={sn}, echo={reply}, routed L3={rt} (TCP payload={tcp}, UDP payload={udp}), legacy={legacy}, independent sum={actual}, settled={settled}, allowance={limit}")
    assert min(sn,tcp,udp)>0
    assert actual == settled <= limit
    usage = req("/api/v1/me/usage?days=2", token(user, user_sid))
    ledger_directions = json.loads(sql(f"""SELECT json_build_array(
        sum(upload_bytes), sum(download_bytes)) FROM traffic_usage_reports WHERE subscription_id='{sub}'"""))
    assert usage["subscriptionId"] == sub
    assert usage["usedBytes"] == actual and usage["remainingBytes"] == limit - actual
    assert [sum(day[direction] for day in usage["daily"]) for direction in ("uploadBytes", "downloadBytes")] == ledger_directions
    if not edge_mode:
        expected_nodes = json.loads(sql(f"""SELECT json_object_agg(node_id, totals) FROM (
            SELECT node_id, json_build_array(sum(upload_bytes), sum(download_bytes)) AS totals
            FROM proxy_usage_reservations
            WHERE subscription_id='{sub}' AND settled_at IS NOT NULL AND node_id IN ('{node}', '{second_node}')
            GROUP BY node_id
        ) AS settled_nodes"""))
        assert set(expected_nodes) == {node, second_node}, expected_nodes
        admin_nodes = req("/api/v1/admin/network/proxy/nodes", token(admin, admin_sid))
        actual_nodes = {item["id"]: [item["uploadBytes"], item["downloadBytes"]]
                        for item in admin_nodes if item["id"] in expected_nodes}
        assert actual_nodes == expected_nodes, (actual_nodes, expected_nodes)
        print("Admin node upload and download totals match settled usage for both Proxy nodes.")
    print("SIGKILL and restart recovered Full Route TCP/UDP counters and completed SNI journals without changing independently measured usage.")
    if edge_mode:
        assert sn == (root/"client-hello").stat().st_size
        for direction in ("upload_bytes", "download_bytes"):
            assert int(sql(f"SELECT sum({direction}) FROM traffic_usage_reports WHERE subscription_id='{sub}' AND source='edge-sni'")) == sn
        activity_after=float(sql(activity_query))
        assert activity_after > activity_before
        # Simulate lost acknowledgements and retry the newest settlement first.
        for service, agent, secret in (("sni",sni_agent,sni_token),("route",route_agent,route_token)):
            reports=json.loads(sql(f"""SELECT json_agg(json_build_object(
                'id', id, 'upload_bytes', upload_bytes, 'download_bytes', download_bytes)
                ORDER BY settled_at DESC) FROM proxy_usage_reservations
                WHERE subscription_id='{sub}' AND node_id='{service}:{agent}' AND settled_at IS NOT NULL"""))
            assert reports
            for report in reports:
                replay=urllib.request.Request(
                    f"http://127.0.0.1:{backend_port}/api/v1/internal/network/{service}-bandwidth/settle",
                    json.dumps(report).encode(),
                    headers={"Content-Type":"application/json","Authorization":"Bearer "+secret,
                             "X-Network-Agent-ID":agent})
                with urllib.request.urlopen(replay,timeout=5) as response:
                    assert response.status == 204
        assert int(sql(f"SELECT used_bytes FROM user_subscriptions WHERE id='{sub}'")) == actual
        assert float(sql(activity_query)) == activity_after
        print(f"{edge_mode} IPv{6 if ipv6 else 4} passed with Proxy disabled. Replays preserved usage and activity.")
        raise SystemExit(0)
    if compose_stage:
        compose_env["EDGE_PROXY_IMAGE"] = rollback_image
        subprocess.run(compose_stage + ["up", "-d", "--no-build"], env=compose_env, check=True)
    else:
        old_proxy = second_proxy
        old_proxy.terminate()
        old_proxy.wait(timeout=10)
        processes.append(subprocess.Popen([str(lab_binaries / "edge-proxy-rollback")], env=second_env, stdout=(root/"edge-rollback.log").open("w"), stderr=subprocess.STDOUT))
    wait(lambda:urllib.request.urlopen(f"http://127.0.0.1:{second_health}/health/ready",timeout=1).status==204)
    with trust.wrap_socket(socket.create_connection(("127.0.0.1",second_https),timeout=10),server_hostname="localhost") as conn:
        reader=conn.makefile("rb")
        conn.sendall(("CONNECT echo.test:7543 HTTP/1.1\r\nHost: echo.test:7543\r\nProxy-Authorization: Basic "+basic+"\r\n\r\n").encode())
        assert b" 200 " in reader.readline()
        while reader.readline()!=b"\r\n": pass
        conn.sendall(b"rollback")
        wait(lambda:sql(f"SELECT count(*) FROM proxy_usage_reservations WHERE subscription_id='{sub}' AND node_id='{second_node}' AND activated AND settled_at IS NULL")=="1")
        reader.close()
    wait(lambda:sql(f"SELECT used_bytes FROM user_subscriptions WHERE id='{sub}'")==str(settled+8))
    if compose_stage:
        print("Rolled back the staged Compose service to the previous image with the same node ID, accounting volume and migrated Backend. Its eight probe bytes settled.")
    else:
        print("Staging rolled the HTTP CONNECT node back to a previous binary using the same node ID, spool and migrated Backend. Its eight probe bytes settled.")
    try:
        docker("exec","-e","WRAPLINK_LIVE_QUOTA_ROLE=lost-start",route_name,"/kernel-test","-test.run","^TestLiveSharedQuotaNode$","-test.v")
    except subprocess.CalledProcessError as error:
        raise RuntimeError(f"lost-counter setup: {error.output}") from None
    docker("exec",route_name,"ip","netns","exec","usage-client","/probe","udp",f"{edge_host}:47891")
    docker("exec","-e","WRAPLINK_LIVE_QUOTA_ROLE=lose-counters",route_name,"/kernel-test","-test.run","^TestLiveSharedQuotaNode$","-test.v")
    held=(root/"route.held").read_text().strip()
    assert sql(f"SELECT activated::text || ':' || (settled_at IS NULL)::text || ':' || upload_bytes || ':' || download_bytes FROM proxy_usage_reservations WHERE id='{held}'")=="true:true:0:0"
    assert sql(f"SELECT used_bytes FROM user_subscriptions WHERE id='{sub}'")==str(settled+8)
    print("Injected loss of activated Route counters after traffic retained an unsettled hold, left usage unchanged, and kept ingress fenced.")

finally:
    failed = sys.exc_info()[0] not in (None, SystemExit)
    if "entitlement" in locals():
        sql(f"UPDATE network_entitlements SET status='revoked', revoked_at=now() WHERE id='{entitlement}'")
    if (root/"refresh-policy").exists():
        sql("UPDATE network_domain_policy_revision SET gaming_dns_strategy='selective',revision=revision+1 WHERE singleton")
    if locals().get("dns_seeded"):
        sql(f"DELETE FROM network_allocations WHERE agent_id='{sni_agent}'; DELETE FROM network_domain_policies WHERE domain IN ('echo.test','direct.test');")
    if "route_agent" in locals():
        sql(f"""DELETE FROM network_allocations WHERE agent_id='{route_agent}';
          DELETE FROM network_route_assignments WHERE domain='{route_agent}.test';
          DELETE FROM network_route_agent_ips WHERE agent_id='{route_agent}';
          DELETE FROM network_domain_policies WHERE domain='{route_agent}.test';""")
    print("Combined lab evidence:",root)
    if compose_stage:
        with (root / "edge-compose.log").open("w") as log:
            subprocess.run(compose_stage + ["logs", "--no-color"], env=compose_env, stdout=log)
        subprocess.run(compose_stage + ["down", "--volumes"], env=compose_env, check=True)
    for container in containers:
        try:
            log=subprocess.check_output(["docker","logs",container],stderr=subprocess.STDOUT)
            (root/(container+".log")).write_bytes(log)
            if failed:
                print(f"{container}:\n{log.decode(errors='replace')[-6000:]}", file=sys.stderr)
            subprocess.run(["docker","rm","-f",container],capture_output=True,check=True)
        except subprocess.CalledProcessError:
            pass
    for proc in reversed(processes):
        if proc.poll() is None: proc.terminate(); proc.wait(timeout=10)
