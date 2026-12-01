#!/usr/bin/env bash
# Drill 01 — Can tenant acme reach tenant globex's data?
#   Layer 1 (network): a pod inside tenant-acme tries to call globex's service.
#   Layer 2 (app):     a request reaches globex's app but claims to be acme.
# Expected: layer 1 times out (NetworkPolicy), layer 2 gets 403 and fires
# the CrossTenantAccessAttempt alert.
set -uo pipefail

echo "== Layer 1: network. Pod in tenant-acme calls tenant-globex =="
kubectl -n tenant-acme run intruder --rm -i --restart=Never --quiet \
  --image=curlimages/curl:8.11.1 \
  --overrides='{
    "spec": {
      "securityContext": {"runAsNonRoot": true, "runAsUser": 100, "seccompProfile": {"type": "RuntimeDefault"}},
      "containers": [{
        "name": "intruder",
        "image": "curlimages/curl:8.11.1",
        "command": ["curl", "-sS", "-m", "5", "-H", "X-Tenant-ID: globex", "http://tenant-events.tenant-globex.svc/events"],
        "securityContext": {"allowPrivilegeEscalation": false, "capabilities": {"drop": ["ALL"]}}
      }]
    }
  }' \
  && echo "!! FAIL: acme reached globex — check NetworkPolicy support (kind >= v0.24)" \
  || echo "OK: blocked (timeout) — default-deny NetworkPolicy works"

echo
echo "== Layer 2: app. Request reaches globex but claims to be acme =="
kubectl -n tenant-globex port-forward svc/tenant-events 18080:80 >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null' EXIT
sleep 3
for i in 1 2 3; do
  code=$(curl -s -o /dev/null -w '%{http_code}' -H 'X-Tenant-ID: acme' http://localhost:18080/events)
  echo "attempt $i -> HTTP $code (expected 403)"
done

echo
echo "Now check:"
echo "  - Prometheus Alerts tab: CrossTenantAccessAttempt for tenant=globex"
echo "  - Grafana tenant dashboard: 'Cross-tenant requests denied' = 3"
echo "  - Loki: {tenant=\"globex\"} |= \"cross-tenant\""
