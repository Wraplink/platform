#!/usr/bin/env python3
"""Read-only acceptance for a provisioned test client. No service mutations."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import ipaddress
import json
import re
import subprocess
import time


def query(server, name, family, tcp, port=53):
    args = ["dig", "-r", "@" + server, "-p", str(port), name + ".", family, "+tries=1",
            "+time=4", "+noall", "+comments", "+answer", "+tcp" if tcp else "+notcp",
            "+ignore"]
    raw = subprocess.check_output(args, text=True, timeout=10)
    status = re.search(r"status: (\w+)", raw)
    if not status or status[1] != "NOERROR" or re.search(r"flags: [^;]*\btc\b", raw):
        raise ValueError(raw)
    rows = [line.split() for line in raw.splitlines() if line and not line.startswith(";")]
    answers = [(str(ipaddress.ip_address(r[4])), int(r[1])) for r in rows
               if len(r) >= 5 and r[3] == family]
    return dict(server=server, name=name, family=family, tcp=tcp, answers=answers)


def verify(rows, inventory, expected, v4_only):
    owners = {}
    for agent, addresses in inventory.items():
        for address in addresses:
            ip = str(ipaddress.ip_address(address))
            if ip in owners:
                raise ValueError("ambiguous inventory " + ip)
            owners[ip] = agent
    if expected not in inventory or not rows:
        raise ValueError("missing expected agent or samples")
    for row in rows:
        empty = v4_only and row["family"] == "AAAA"
        if bool(row["answers"]) == empty:
            raise ValueError(f"unexpected answer count {row}")
        for ip, ttl in row["answers"]:
            if owners.get(ip) != expected or ttl < 0 or ipaddress.ip_address(ip).version != (4 if row["family"] == "A" else 6):
                raise ValueError(f"wrong edge or address family {row}")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--dns", nargs="+", required=True, type=ipaddress.ip_address)
    p.add_argument("--names", nargs="+", required=True)
    p.add_argument("--port", type=int, default=53)
    p.add_argument("--inventory", required=True)
    p.add_argument("--expect", required=True)
    p.add_argument("--v4-only", action="store_true", help="agent has no IPv6 listener")
    p.add_argument("--https", action="store_true")
    p.add_argument("--after-ttl", action="store_true")
    args = p.parse_args()
    if len(set(args.dns)) < 2 or any(not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9.-]*[a-zA-Z0-9]", n) for n in args.names):
        p.error("provide two distinct controller IPs and bare DNS names")
    with open(args.inventory) as f:
        inventory = json.load(f)
    for iteration in range(2 if args.after_ttl else 1):
        with ThreadPoolExecutor(max_workers=16) as pool:
            jobs = [pool.submit(query, str(server), name, family, tcp, args.port)
                    for server in args.dns for name in args.names
                    for family in ("A", "AAAA") for tcp in (False, True)]
            rows = [job.result() for job in jobs]
        print(json.dumps(dict(timestamp=time.time(), samples=rows)), flush=True)
        verify(rows, inventory, args.expect, args.v4_only)
        targets = {(r["name"], ip) for r in rows for ip, _ in r["answers"]}
        if args.https:
            for name, ip in sorted(targets):
                host = f"[{ip}]" if ":" in ip else ip
                subprocess.run(["curl", "-q", "--noproxy", "*", "--max-time", "12",
                                "-sSI", "-o", "/dev/null", "-w", "%{remote_ip} %{http_code}\\n",
                                "--resolve", f"{name}:443:{host}", f"https://{name}/"], check=True)
        if args.after_ttl and iteration == 0:
            time.sleep(1 + max(ttl for r in rows for _, ttl in r["answers"]))


if __name__ == "__main__":
    main()
