#!/usr/bin/env python3
"""Compare equivalent HTTP or SOCKS5 proxy setups using a fixed HTTPS object."""

import argparse
import concurrent.futures
import json
import statistics
import subprocess
import time
from urllib.parse import urlsplit


def fetch(proxy, url, expected_size, interface):
    command = [
        "curl", "--silent", "--show-error", "--fail", "--max-time", "120",
        "--noproxy", "", "--proxy", proxy, "--output", "/dev/null",
        "--write-out", "%{json}", url,
    ]
    if interface:
        command[1:1] = ["--interface", interface]
    result = json.loads(subprocess.check_output(command))
    if result["size_download"] != expected_size:
        raise ValueError(f"expected {expected_size} bytes, got {result['size_download']}")
    return result


def percentile(values, proportion):
    return statistics.quantiles(values, n=100, method="inclusive")[proportion - 1] if len(values) > 1 else values[0]


def run(proxy, args):
    start = time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.concurrency) as pool:
        results = list(pool.map(lambda _: fetch(proxy, args.url, args.bytes, args.interface), range(args.requests)))
    elapsed = time.monotonic() - start
    return {
        "requests": len(results),
        "bytes": sum(row["size_download"] for row in results),
        "elapsed_seconds": elapsed,
        "goodput_mbps": args.bytes * len(results) * 8 / elapsed / 1e6,
        "tcp_connect_p50_ms": 1000 * statistics.median(row["time_connect"] for row in results),
        "first_byte_p95_ms": 1000 * percentile([row["time_starttransfer"] for row in results], 95),
        "total_p95_ms": 1000 * percentile([row["time_total"] for row in results], 95),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wraplink", required=True, help="WrapLink proxy URL without embedded credentials")
    parser.add_argument("--v2ray", required=True, help="V2Ray proxy URL with the same scheme")
    parser.add_argument("--url", required=True, help="HTTPS URL of the fixed-size origin object")
    parser.add_argument("--bytes", required=True, type=int, help="Expected response payload size")
    parser.add_argument("--interface", help="Bind curl to the source address authorized in WrapLink")
    parser.add_argument("--requests", default=20, type=int)
    parser.add_argument("--concurrency", default=4, type=int)
    args = parser.parse_args()
    wraplink, v2ray = [urlsplit(value) for value in [args.wraplink, args.v2ray]]
    if (args.bytes < 1 or args.requests < 1 or args.concurrency < 1 or
            wraplink.scheme != v2ray.scheme or wraplink.username or v2ray.username or
            urlsplit(args.url).scheme != "https"):
        parser.error("Use positive limits, equivalent credential-free proxy schemes and a fixed HTTPS object")
    for proxy in [args.wraplink, args.v2ray]:
        fetch(proxy, args.url, args.bytes, args.interface)
    for round_number, order in enumerate([("wraplink", "v2ray"), ("v2ray", "wraplink")], start=1):
        for name in order:
            print(json.dumps({"round": round_number, "proxy": name, **run(getattr(args, name), args)}), flush=True)


if __name__ == "__main__":
    main()
