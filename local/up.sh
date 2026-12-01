#!/usr/bin/env bash
# Builds the whole platform on a local kind cluster (free, ~10-15 minutes).
# Usage: bash local/up.sh            # everything
#        SKIP_FALCO=1 bash local/up.sh   # if Falco cannot start on your kernel
set -euo pipefail

cd "$(dirname "$0")/.."
CLUSTER=reflow
IMAGE=ghcr.io/arun-singh-chauhan-09/reflow-multitenant-secure-platform:0.1.0

for tool in docker kind kubectl helm python3; do
  command -v "$tool" >/dev/null || { echo "missing: $tool"; exit 1; }
done

step() { printf '\n==> %s\n' "$*"; }

step "kind cluster"
if ! kind get clusters | grep -qx "$CLUSTER"; then
  kind create cluster --config local/kind-config.yaml
fi
kubectl config use-context "kind-$CLUSTER" >/dev/null

step "build the app image and load it into kind (no registry needed)"
docker build -t "$IMAGE" app/
kind load docker-image "$IMAGE" --name "$CLUSTER"

step "helm repositories"
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null
helm repo add grafana https://grafana.github.io/helm-charts >/dev/null
helm repo add falcosecurity https://falcosecurity.github.io/charts >/dev/null
helm repo update >/dev/null

step "monitoring: Prometheus, Alertmanager, Grafana, Loki, Alloy"
helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace -f observability/values-kube-prometheus-stack.yaml --wait --timeout 10m
helm upgrade --install loki grafana/loki -n monitoring -f observability/values-loki.yaml --wait --timeout 10m
helm upgrade --install alloy grafana/alloy -n monitoring -f observability/values-alloy.yaml --wait
kubectl apply -f observability/alerts.yaml
kubectl -n monitoring create configmap reflow-dashboards \
  --from-file=observability/dashboards/ --dry-run=client -o yaml \
  | kubectl label --local -f - grafana_dashboard=1 -o yaml \
  | kubectl apply -f -

if [[ "${SKIP_FALCO:-0}" != "1" ]]; then
  step "runtime security: Falco + falcosidekick -> Alertmanager"
  helm upgrade --install falco falcosecurity/falco -n falco --create-namespace \
    -f security/falco/values-falco.yaml \
    --set-file 'customRules.reflow-rules\.yaml=security/falco/reflow-rules.yaml' \
    --wait --timeout 10m || echo "!! Falco did not become ready — see README (WSL2 note). Continuing."
fi

step "Argo CD"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side --force-conflicts \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=5m
kubectl -n argocd rollout status deploy/argocd-applicationset-controller --timeout=5m

step "tenant namespaces and encryption keys (keys never go into Git)"
for f in tenants/*.yaml; do
  t=$(awk '/^name:/ {print $2}' "$f")
  ns="tenant-$t"
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
  kubectl label namespace "$ns" --overwrite \
    "reflow.dev/tenant=$t" \
    pod-security.kubernetes.io/enforce=restricted \
    pod-security.kubernetes.io/enforce-version=latest >/dev/null
  if ! kubectl -n "$ns" get secret tenant-key >/dev/null 2>&1; then
    key=$(python3 -c 'import base64,os; print(base64.urlsafe_b64encode(os.urandom(32)).decode())')
    kubectl -n "$ns" create secret generic tenant-key --from-literal=key="$key" >/dev/null
    echo "created key for $t"
  fi
done

step "tenants via GitOps (ApplicationSet reads tenants/*.yaml from GitHub)"
kubectl apply -f argocd/project.yaml
kubectl apply -f argocd/tenants-appset.yaml

for f in tenants/*.yaml; do
  t=$(awk '/^name:/ {print $2}' "$f")
  echo "waiting for tenant-$t ..."
  until kubectl -n "tenant-$t" get deploy tenant-events >/dev/null 2>&1; do sleep 5; done
  kubectl -n "tenant-$t" rollout status deploy/tenant-events --timeout=5m
done

step "done"
cat <<'EOF'
Open the UIs:      bash local/ui.sh
Run the drills:    see drills/README.md
Tear down:         bash local/down.sh
EOF
