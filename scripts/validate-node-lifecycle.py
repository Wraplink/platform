#!/usr/bin/env python3
"""Active probes for a dedicated WrapLink staging network. See docs/stage-152.md."""
import argparse
import fcntl
import http.client
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import signal
import socket
import ssl
import subprocess
import sys
import time
from urllib.parse import quote

LAB = ipaddress.ip_network("198.18.0.0/15")
KINDS = {"dns":"dns", "sni":"edge", "tcp":"edge", "udp":"edge",
         "tcp_udp":"edge", "http":"proxy", "socks5":"proxy"}


def require(ok, msg):
    if not ok:
        raise ValueError(msg)


def validate(cfg):
    require(cfg["environment"] == "isolated-wraplink-152", "wrong lab marker")
    require(ipaddress.ip_address(cfg["api"]) in LAB, "unexpected API address")
    require(set(cfg["pairs"]) == set(KINDS), "missing capability")
    ids, addresses = set(), {cfg["api"]}
    for kind, pair in cfg["pairs"].items():
        require(len(pair) == 2, "need a primary and a standby for " + kind)
        for node in pair:
            name, ip, port = node
            require(re.fullmatch(r"[a-zA-Z0-9_-]{1,100}", name) and name not in ids, "invalid or repeated ID")
            require(ipaddress.ip_address(ip) in LAB and ip not in addresses, "invalid or repeated address")
            require(type(port) is int and 0 < port < 65536, "invalid port")
            ids.add(name)
            addresses.add(ip)
    for name in [cfg["origin"], cfg["sni"]]:
        require(re.fullmatch(r"[a-z0-9-]+(?:[.][a-z0-9-]+)*[.]test", name), "use .test names")
    require(cfg["origin"] != cfg["sni"], "use distinct origin and SNI names")


def wait_for(label, fn):
    end = time.monotonic() + 150
    while True:
        try:
            if fn():
                return
        except (OSError, subprocess.TimeoutExpired, http.client.HTTPException):
            pass
        if time.monotonic() >= end:
            raise TimeoutError(label)
        time.sleep(2)


def resolve(ip, port, name, refused=False):
    p = subprocess.run(["dig", "-r", "@"+ip, "-p", str(port), name, "A",
                        "+time=2", "+tries=1", "+noall", "+comments", "+answer"],
                       timeout=5, capture_output=True, text=True)
    if p.returncode:
        raise OSError("missing DNS response from " + ip)
    records = {r.split()[-1] for r in p.stdout.splitlines()
               if len(r.split()) == 5 and r.split()[-2] == "A"}
    if refused:
        return "status: SERVFAIL," in p.stdout and not records
    return records if "status: NOERROR," in p.stdout else set()


class Lab:
    def __init__(self, cfg, token, ca):
        self.cfg, self.token = cfg, token
        self.tls_ca = ca
        self.tls = ssl.create_default_context(cafile=ca)
        self.pairs = cfg["pairs"]

    def status(self, kind, node, enabled=None):
        path = "/api/v1/admin/network/nodes/" + KINDS[kind] + "/" + quote(node[0]) + "/status"
        client = http.client.HTTPSConnection(self.cfg["api"], 443, timeout=6, context=self.tls)
        try:
            body = None if enabled is None else json.dumps({"enabled":enabled,"reason":"isolated release test"})
            client.request("GET" if body is None else "PUT", path, body,
                           {"Authorization":"Bearer "+self.token, "Content-Type":"application/json"})
            res = client.getresponse()
            require(res.status in (200, 202), f"{kind} API returned {res.status}")
            data = json.loads(res.read())
            if enabled is not None:
                require(data["enabled"] is enabled, "unexpected administrative state")
                if not enabled:
                    require(not data["eligible"], "disabled node still eligible")
            return data
        finally:
            client.close()

    def ready(self, kind, node, enabled):
        data = self.status(kind, node)
        return (data["enabled"] is enabled and not data["pending"]
                and data["eligible"] is enabled and (enabled or data["allocations"] == 0))

    def probe(self, kind, node):
        _, ip, port = node
        nonce = secrets.token_hex(16)
        if kind == "dns":
            return len(resolve(ip, port, self.cfg["sni"])) == 1
        if kind in ("tcp", "udp", "tcp_udp"):
            for proto in (["tcp","udp"] if kind == "tcp_udp" else [kind]):
                typ = socket.SOCK_STREAM if proto == "tcp" else socket.SOCK_DGRAM
                with socket.socket(socket.AF_INET, typ) as s:
                    s.settimeout(4)
                    s.connect((ip, port))
                    s.sendall(nonce.encode())
                    if typ == socket.SOCK_STREAM:
                        with s.makefile("rb") as stream:
                            reply = stream.read(len(nonce))
                    else:
                        reply = s.recv(256)
                    require(reply == nonce.encode(), "echo mismatch")
            return True
        host = self.cfg["sni" if kind == "sni" else "origin"]
        cmd = ["curl", "-q", "-fsS", "--max-time", "6", "--cacert", self.tls_ca,
               "--noproxy", "", "--proto", "=https"]
        if kind == "sni":
            cmd += ["--resolve", f"{host}:{port}:{ip}"]
        else:
            cmd += ["--proxy", ("http" if kind == "http" else "socks5h")+f"://{ip}:{port}"]
            port = 443
        cmd += [f"https://{host}:{port}/echo/{nonce}"]
        p = subprocess.run(cmd, capture_output=True, timeout=8, env={"PATH":"/usr/bin:/bin"})
        if p.returncode not in (0, 7, 22, 28, 35, 52, 55, 56, 97):
            raise RuntimeError(f"curl probe error {p.returncode}")
        if p.returncode == 0:
            require(p.stdout.strip() == nonce.encode(), "unexpected origin response")
        return p.returncode == 0

    def blocked(self, kind, node):
        if kind == "dns":
            return resolve(*node[1:], self.cfg["sni"], refused=True)
        for mode in (["tcp","udp"] if kind == "tcp_udp" else [kind]):
            try:
                if self.probe(mode, node):
                    return False
            except (ConnectionRefusedError, ConnectionResetError, socket.timeout):
                continue
        return True

    def serving(self, kind, node):
        if kind == "sni":
            if any(resolve(*dns[1:], self.cfg["sni"]) != {node[1]} for dns in self.pairs["dns"]):
                return False
        return self.probe(kind, node)

    def exercise(self, kind, owner, spare):
        print(kind, "disabling", owner[0], flush=True)
        require(self.ready(kind, owner, True) and self.ready(kind, spare, True), "pair not ready")
        require(self.serving(kind, owner), "initial traffic failed")
        if kind != "dns":
            require(self.blocked(kind, spare), "unexpected traffic on standby")
        try:
            self.status(kind, owner, False)
            wait_for("disable acknowledgment", lambda: self.ready(kind, owner, False))
            wait_for("replacement traffic", lambda: self.serving(kind, spare) and self.blocked(kind, owner))
            for _ in range(3):
                require(self.blocked(kind, owner), "disabled node still serving")
                require(self.ready(kind, owner, False) and self.serving(kind, spare), "unstable failover")
        finally:
            self.status(kind, owner, True)
            wait_for("enable acknowledgment", lambda: self.ready(kind, owner, True))
        if kind != "dns":
            require(self.serving(kind, spare), "healthy replacement lost after enable")
        else:
            require(self.serving(kind, owner), "resolver failed to recover")

    def run(self):
        for kind in KINDS:
            a,b = self.pairs[kind]
            require(all(self.ready(kind, n, True) for n in (a,b)), kind+" preflight failed")
            require(self.serving(kind, a), kind+" primary traffic failed")
            if kind == "dns":
                require(self.serving(kind,b), "standby DNS failed")
            else:
                require(self.blocked(kind,b), kind+" standby already serves the session")
        for kind in KINDS:
            a,b = self.pairs[kind]
            self.exercise(kind,a,b)
            self.exercise(kind,b,a)
            require(self.serving(kind,a), kind+" recovery failed")
            print("PASS",kind,flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path)
    parser.add_argument("--execute-isolated-stage", action="store_true")
    args = parser.parse_args()
    cfg = json.loads(args.config.read_text())
    validate(cfg)
    if not args.execute_isolated_stage:
        print("Configuration valid only. No probes executed.")
        return
    require(sys.platform == "linux" and os.geteuid() != 0, "run as unprivileged staging user")
    require(Path("/run/wraplink-stage-152").read_text().strip() == "synthetic-only", "missing lab marker")
    require(not subprocess.check_output(["ip","route","show","default"]).strip(), "remove default route")
    require(not subprocess.check_output(["ip","-6","route","show","default"]).strip(), "remove IPv6 default route")
    folder = args.config.resolve().parent
    with (folder/"stage.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        secret = folder/"admin.token"
        require(secret.stat().st_mode & 0o077 == 0, "use chmod 600 admin.token")
        token = secret.read_text().strip()
        require(token and token.isascii() and not any(c.isspace() for c in token), "invalid token")
        ca = str(folder/"lab-ca.pem")
        lab = Lab(cfg, token, ca)
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
        lab.run()
        print("PASS all staging traffic probes")


if __name__ == "__main__":
    main()
