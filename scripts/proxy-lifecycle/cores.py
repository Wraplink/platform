"""Run from the isolated lifecycle lab with TEST_PROXY_CORES=1."""
import json
import os
import socket
import subprocess
import sys
import tempfile
import time

lab = json.load(sys.stdin)
generator = """
import {v2rayConfig} from './web/src/components/connection/v2ray.ts';
import {readFileSync} from 'node:fs';
const [mode, port, auth] = JSON.parse(readFileSync(0));
console.log(v2rayConfig(mode, {address:['tls','https'].includes(mode)?'localhost':'127.0.0.1', port:String(port)}, 'lab', auth ?? undefined));
"""


def manual(mode, port, auth):
    server = dict(address="localhost" if mode in ("tls", "https") else "127.0.0.1", port=port)
    if auth:
        server["users"] = [{"user": auth["username"], "pass": auth["password"]}]
    outbound = dict(protocol="http" if mode.startswith("http") else "socks",
                    settings=dict(servers=[server]))
    if mode in ("https", "tls"):
        outbound["streamSettings"] = dict(network="tcp", security="tls",
                                          tlsSettings=dict(serverName="localhost"))
    return dict(inbounds=[dict(listen="127.0.0.1", protocol="socks", port=10808,
                               settings=dict(auth="noauth"))], outbounds=[outbound])


def exchange(core, config):
    with socket.socket() as reserve:
        reserve.bind(("127.0.0.1", 0))
        port = reserve.getsockname()[1]
    tls = config["outbounds"][0].get("streamSettings", {}).get("tlsSettings")
    if tls:
        tls["certificates"] = [dict(usage="verify", certificateFile=os.environ["SSL_CERT_FILE"])]
    config["inbounds"][0]["port"] = port
    with tempfile.NamedTemporaryFile(suffix=".json") as f:
        f.write(json.dumps(config).encode())
        f.flush()
        proc = subprocess.Popen([core, "run", "-c", f.name], stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL)
        try:
            for _ in range(100):
                if proc.poll() is not None:
                    raise RuntimeError("core failed to load JSON")
                try:
                    sock = socket.create_connection(("127.0.0.1", port), timeout=5)
                    break
                except ConnectionRefusedError:
                    time.sleep(.025)
            else:
                raise RuntimeError("core startup timed out")
            with sock:
                sock.sendall(bytes([5, 1, 0]))
                assert sock.recv(2, socket.MSG_WAITALL) == bytes([5, 0])
                host = b"example.com"
                sock.sendall(bytes([5, 1, 0, 3, len(host)]) + host + bytes([1, 187]))
                try:
                    reply = sock.recv(10, socket.MSG_WAITALL)
                    if reply[:2] != bytes([5, 0]):
                        return False
                    sock.sendall(b"wraplink")
                    return sock.recv(8, socket.MSG_WAITALL) == b"wraplink"
                except ConnectionError:
                    return False
        finally:
            proc.terminate()
            proc.wait(timeout=5)


for mode, port in lab["ports"].items():
    for kind in ("ip", "password", "invalid"):
        auth = lab["credential"] if kind != "ip" else None
        if kind == "invalid":
            auth = dict(auth, password="!" * 43)
        generated = json.loads(subprocess.check_output(
            ["node", "--no-warnings", "--input-type=module", "-e", generator],
            input=json.dumps([mode, port, auth]).encode()))
        for core in ("xray", "v2ray"):
            for name, config in (("manual", manual(mode, port, auth)), ("generated", generated)):
                print(core, mode, kind, name, flush=True)
                if exchange(core, config) != (kind != "invalid"):
                    raise RuntimeError("unexpected tunnel result")
