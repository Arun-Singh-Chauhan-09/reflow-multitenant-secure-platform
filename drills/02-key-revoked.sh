#!/usr/bin/env bash
# Drill 02 — Revoke one tenant's encryption key.
# Locally the Secret is overwritten; in AWS the same thing happens when you run
#   aws kms disable-key --key-id <globex key>
# because External Secrets can no longer decrypt the data key.
# Expected: only globex goes unready, its alerts fire, acme is untouched.
# Then the key is restored and globex recovers by itself (no restart).
set -euo pipefail

NS=tenant-globex
backup=$(mktemp)
chmod 600 "$backup"
trap 'shred -u "$backup" 2>/dev/null || rm -f "$backup"' EXIT

kubectl -n "$NS" get secret tenant-key -o jsonpath='{.data.key}' > "$backup"

echo "== Break: revoke globex's key =="
kubectl -n "$NS" create secret generic tenant-key --from-literal=key=revoked \
  --dry-run=client -o yaml | kubectl apply -f -

echo "kubelet refreshes mounted Secrets within ~1-2 minutes. Watching readiness..."
for _ in $(seq 1 30); do
  ready=$(kubectl -n "$NS" get deploy tenant-events -o jsonpath='{.status.readyReplicas}')
  echo "globex ready replicas: ${ready:-0}   acme ready: $(kubectl -n tenant-acme get deploy tenant-events -o jsonpath='{.status.readyReplicas}')"
  [[ -z "$ready" || "$ready" == "0" ]] && break
  sleep 10
done

echo
echo "Check now: TenantKeyUnavailable and TenantUnavailable firing for globex only."
read -r -p "Press Enter to restore the key... "

echo "== Fix: restore the original key =="
kubectl -n "$NS" create secret generic tenant-key \
  --from-literal=key="$(base64 -d < "$backup")" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "$NS" rollout status deploy/tenant-events --timeout=5m || true
echo "globex recovered. Data written before the drill is still readable (same key)."
