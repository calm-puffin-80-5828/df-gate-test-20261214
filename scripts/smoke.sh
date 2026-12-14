#!/usr/bin/env bash
# smoke.sh — gate smoke test, runs inside the --network none container
# network namespace via docker exec (host cannot reach its ports).
# Probes the real skeleton endpoints: GET /health, POST /items, GET /items.
set -uo pipefail

CONTAINER="${DF_CONTAINER:?DF_CONTAINER 未设置}"

docker exec "$CONTAINER" python3 - <<'PY'
import json, urllib.request

def call(method, path, payload=None):
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        f"http://127.0.0.1:8080{path}", data=data, method=method,
        headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=5) as r:
        return r.status, json.loads(r.read())

status, body = call("GET", "/health")
assert status == 200 and body.get("status") == "ok", (status, body)
status, body = call("POST", "/items", {"name": "gate-smoke"})
assert status == 201 and body.get("name") == "gate-smoke", (status, body)
status, body = call("GET", "/items")
assert status == 200 and any(i["name"] == "gate-smoke" for i in body["items"]), (status, body)
print("smoke PASS: /health ok, POST /items 201, GET /items roundtrip ok")
PY
