#!/usr/bin/env bash
# Drill 03 — Someone gets a shell in a tenant pod and reads the key.
# Expected: Falco raises "Shell spawned in tenant container" (WARNING) and
# "Tenant encryption key read by unexpected process" (CRITICAL); falcosidekick
# forwards both to Alertmanager.
# Note: only cluster admins can exec — the tenant-operator Role has no pods/exec.
set -euo pipefail

kubectl -n falco get ds falco >/dev/null 2>&1 || { echo "Falco is not installed (SKIP_FALCO?)"; exit 1; }

echo "== Simulate the intrusion =="
kubectl -n tenant-acme exec deploy/tenant-events -- sh -c 'cat /var/run/tenant-key/key > /dev/null; echo done'

sleep 5
echo
echo "== Falco saw =="
kubectl -n falco logs ds/falco -c falco --since=2m | grep -E 'Shell in tenant|Tenant key read' || echo "(nothing yet — wait a few seconds and re-run the logs command)"

echo
echo "Check Alertmanager (localhost:9093): alerts from source falco."
echo "Proof the tenant role cannot do this:"
echo "  kubectl auth can-i create pods/exec -n tenant-acme --as=x --as-group=tenant:acme:admins   # -> no"
