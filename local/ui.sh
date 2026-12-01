#!/usr/bin/env bash
# Port-forwards Grafana, Prometheus, Alertmanager and Argo CD, and prints the logins.
# Ctrl+C stops all of them.
set -euo pipefail

pids=()
fwd() { kubectl -n "$1" port-forward "svc/$2" "$3:$4" >/dev/null 2>&1 & pids+=($!); }
trap 'kill "${pids[@]}" 2>/dev/null' EXIT

fwd monitoring kube-prometheus-stack-grafana        3000 80
fwd monitoring kube-prometheus-stack-prometheus     9090 9090
fwd monitoring kube-prometheus-stack-alertmanager   9093 9093
fwd argocd     argocd-server                        8443 443

grafana_pw=$(kubectl -n monitoring get secret kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' | base64 -d)
argocd_pw=$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)

cat <<EOF
Grafana       http://localhost:3000   admin / $grafana_pw   (dashboard: "Reflow — Tenant overview")
Prometheus    http://localhost:9090   (Alerts tab)
Alertmanager  http://localhost:9093
Argo CD       https://localhost:8443  admin / $argocd_pw
EOF
wait
