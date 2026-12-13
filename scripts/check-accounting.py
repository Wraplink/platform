"""Validate resolved Compose settings without printing credentials."""
import json
import re
import sys

services = json.load(sys.stdin)["services"]
errors = []
for name in ("backend", "dns-control", "edge-agent"):
    if name not in services:
        continue
    env = services[name]["environment"]
    def enabled(key):
        value = env.get(key, "false")
        if value not in ("true", "false"):
            errors.append(f"{name} requires true or false for {key}")
        return value == "true"
    strict = enabled("WRAPLINK_REQUIRE_SHARED_EDGE_QUOTA")
    shared = enabled("WRAPLINK_SHARED_ALLOCATIONS_ENABLED")
    if strict and not shared:
        errors.append(f"{name} requires WRAPLINK_SHARED_ALLOCATIONS_ENABLED=true before strict cutover")
    if shared and len((env.get("NETWORK_CONTROL_KEY" if name == "edge-agent" else "NETWORK_CONTROL_SYNC_KEY") or "").strip()) < 32:
        errors.append(f"{name} requires a matching NETWORK_CONTROL_SYNC_KEY of at least 32 characters")
    if name == "dns-control" and shared and not enabled("WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED"):
        errors.append("Enable WRAPLINK_BACKEND_AGENT_SNAPSHOT_ENABLED on DNS Control for shared allocations")
    if name == "backend":
        sessions = enabled("WRAPLINK_NETWORK_SESSIONS_ENABLED")
        if strict and not sessions:
            errors.append("Enable WRAPLINK_NETWORK_SESSIONS_ENABLED before strict cutover")
        if not re.fullmatch(r"[1-9][0-9]*", env["WRAPLINK_HOLD_ALERT_COUNT"]):
            errors.append("WRAPLINK_HOLD_ALERT_COUNT must be a positive integer")
        if not re.fullmatch(r"[1-9][0-9]*[mh]", env["WRAPLINK_HOLD_ALERT_AGE"]):
            errors.append("Use whole minutes or hours for WRAPLINK_HOLD_ALERT_AGE")
        if not env.get("WRAPLINK_SLACK_WEBHOOK_URL"):
            print("Hold alerts will be logged and queued locally. Slack delivery is disabled.", file=sys.stderr)
    if name == "edge-agent":
        route = enabled("WRAPLINK_ROUTE_SHARED_QUOTA")
        sni = enabled("WRAPLINK_SNI_SHARED_QUOTA")
        legacy = enabled("EDGE_ROUTE_USAGE_ENABLED")
        if (strict or route) and legacy:
            errors.append("Drain legacy reports and disable EDGE_ROUTE_USAGE_ENABLED before strict metering")
        if strict or sni or route:
            if len(env.get("WRAPLINK_SESSION_AGENT_TOKEN") or "") < 32:
                errors.append("Provision a separate WRAPLINK_SESSION_AGENT_TOKEN on this edge")
            if not env.get("WRAPLINK_BACKEND_URL","").startswith("https://"):
                errors.append("Use HTTPS for WRAPLINK_BACKEND_URL")
        if not (strict or sni or route or env.get("EDGE_USAGE_OUTBOX_DIR")):
            errors.append("No metering selected. See docs/bandwidth-accounting.md for legacy drain and strict setup")
        directory = env.get("EDGE_USAGE_OUTBOX_DIR") or "/var/lib/edge-agent/usage"
        if not any(v["target"] == directory and not v.get("read_only") for v in services[name]["volumes"]):
            errors.append("Mount the configured EDGE_USAGE_OUTBOX_DIR as a writable persistent volume")
if errors:
    sys.exit("\n".join(errors))
