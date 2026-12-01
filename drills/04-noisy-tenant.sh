#!/usr/bin/env bash
# Drill 04 — globex (standard tier) tries to take more than its share.
#   a) It scales to 10 replicas: the ResourceQuota lets only 4 run.
#   b) It floods its API: TenantRequestSpike fires; acme's latency stays flat.
set -euo pipefail

NS=tenant-globex

echo "== a) Scale globex to 10 replicas =="
# Argo CD self-heal would undo this, so pause it for the drill.
kubectl -n argocd patch application tenant-globex --type merge \
  -p '{"spec":{"syncPolicy":{"automated":null}}}'
kubectl -n "$NS" scale deploy tenant-events --replicas=10
sleep 15
kubectl -n "$NS" get deploy tenant-events
echo "Quota events:"
kubectl -n "$NS" get events --field-selector reason=FailedCreate -o custom-columns=MSG:.message | grep -m3 'exceeded quota' || true
kubectl -n "$NS" describe resourcequota tenant-quota | sed -n '/Resource/,$p'

echo
echo "== b) Flood globex's API for 3 minutes =="
kubectl -n "$NS" port-forward svc/tenant-events 18081:80 >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null' EXIT
sleep 3
python3 "$(dirname "$0")/load.py" --url http://localhost:18081/events --tenant globex --seconds 180 --workers 8

echo
echo "Check: TenantRequestSpike for globex in Prometheus; acme p95 flat on the dashboard;"
echo "globex's estimated monthly cost went up after the scale-out."

echo
echo "== Fix: back to normal and hand control back to Argo CD =="
kubectl -n "$NS" scale deploy tenant-events --replicas=2
kubectl -n argocd patch application tenant-globex --type merge \
  -p '{"spec":{"syncPolicy":{"automated":{"prune":true,"selfHeal":true}}}}'
