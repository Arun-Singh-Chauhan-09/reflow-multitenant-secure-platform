# reflow-multitenant-secure-platform

> **Not affiliated with Reflow.** This is an independent portfolio project I built
> to show how I would approach the problems in Reflow's *DevOps & Security
> Engineer* role. All tenants, names and data are made up.

A SaaS platform has to run many enterprise customers on shared infrastructure
**without any customer seeing, slowing down or paying for another**, and it has
to prove that to auditors. This repo is a small, runnable version of that:

| Problem in the job description | What this repo does |
|---|---|
| Isolated multi-tenant environments for enterprise customers | Namespace per tenant, default-deny NetworkPolicy, Pod Security `restricted`, ResourceQuota, scoped RBAC; in AWS a separate KMS key, S3 bucket, secret and IAM role per tenant |
| Data protection and encryption | Every event is encrypted with the tenant's own key before it is stored; revoking one key locks only that tenant ("crypto-shredding") |
| Threat detection | Falco runtime rules for tenant pods, GuardDuty (EKS audit, runtime, S3), CloudTrail with log validation, all routed to on-call |
| Monitoring, alerting, dashboards | Prometheus, Alertmanager, Grafana, Loki; per-tenant dashboard; 99.9% SLO with burn-rate alerts |
| Balancing performance, cost and reliability | Per-tenant cost estimate, quotas against noisy neighbours, single NAT and Graviton DB in the demo with the production trade-off written next to it |
| IaC, CI/CD, GitOps | Terraform (AWS + Cloudflare), GitHub Actions with Trivy/Checkov, signed images, Argo CD ApplicationSet: one YAML file = one new tenant |
| Migration to a more efficient, secure architecture | [`docs/MIGRATION.md`](docs/MIGRATION.md): a Heroku-style app moved to EKS without changing app code |
| Security reviews, compliance, audits | [`docs/COMPLIANCE.md`](docs/COMPLIANCE.md): controls mapped to ISO 27001 / SOC 2 with where the evidence lives |
| Cloudflare (bonus) | DNS, strict TLS, WAF rules and rate limiting as Terraform |

## Architecture

```mermaid
flowchart LR
    U[Customer] -->|HTTPS| CF[Cloudflare<br/>WAF · rate limit · TLS]
    CF --> LB[AWS LB] --> IN[ingress-nginx]
    subgraph EKS
      IN --> A[tenant-acme<br/>app + quota + netpol]
      IN --> G[tenant-globex<br/>app + quota + netpol]
      A -. blocked .- G
      F[Falco] --> AM[Alertmanager]
      P[Prometheus] --> AM
      L[Loki] --- GR[Grafana]
      P --- GR
      ARGO[Argo CD<br/>ApplicationSet] -->|tenants/*.yaml| A & G
    end
    A --> KA[(KMS key acme<br/>S3 acme)]
    G --> KG[(KMS key globex<br/>S3 globex)]
    GD[GuardDuty · CloudTrail] --> SNS[SNS → on-call]
```

## Repository layout

```
app/                    Python tenant-events API (stdlib + cryptography), tests, Dockerfile, Procfile
charts/tenant-app/      Helm chart: everything one tenant gets in Kubernetes
tenants/                One file per tenant — the only thing you edit to onboard a customer
argocd/                 AppProject guardrails + ApplicationSet
observability/          Alerts/recording rules, Grafana dashboard, Prometheus/Loki/Alloy values
security/falco/         Runtime detection rules + Falco values
terraform/aws/          VPC, EKS, RDS, GuardDuty, CloudTrail, per-tenant module (KMS, S3, secret, IRSA)
terraform/cloudflare/   DNS, TLS, WAF, rate limiting
local/                  kind cluster: up.sh, ui.sh, down.sh
drills/                 Four failure drills and their write-ups
docs/                   MIGRATION.md, COMPLIANCE.md
```

## Run it locally (free)

Needs Docker, kind ≥ v0.24, kubectl, helm and Python 3. Works on WSL2.

```bash
bash local/up.sh        # ~10-15 min the first time
bash local/ui.sh        # Grafana, Prometheus, Alertmanager, Argo CD + logins
```

Try the API:

```bash
kubectl -n tenant-acme port-forward svc/tenant-events 8080:80 &
curl -s -X POST localhost:8080/events -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"type":"task.done"}'
curl -s localhost:8080/events -H 'X-Tenant-ID: acme'
curl -s localhost:8080/events -H 'X-Tenant-ID: globex'     # 403 — wrong tenant
```

Onboard a third tenant: copy `tenants/globex.yaml` to `tenants/initech.yaml`,
change the name, push, and create its key (see `local/up.sh`). Argo CD does the rest.

**WSL2 note:** Falco uses the `modern_ebpf` driver, which needs a kernel with BTF.
If Falco does not start, run `SKIP_FALCO=1 bash local/up.sh`; drill 03 then
stays a documented scenario.

## Failure drills

Each drill breaks one thing on purpose. The full write-ups are in [`drills/README.md`](drills/README.md).

| # | Break | What should catch it | Fix |
|---|---|---|---|
| 01 | Tenant acme calls tenant globex | NetworkPolicy drops it; app returns 403; `CrossTenantAccessAttempt` | Nothing to fix: this proves isolation |
| 02 | Revoke globex's encryption key | Only globex goes unready; `TenantKeyUnavailable` | Restore key; recovers with no restart |
| 03 | Shell in a tenant pod reads the key | Falco → Alertmanager (CRITICAL) | Least-privilege RBAC: tenants cannot `exec` |
| 04 | globex scales to 10 pods and floods its API | ResourceQuota caps it at 4; `TenantRequestSpike`; acme latency flat | Quotas per tier; Cloudflare rate limit in front |

## Status

| Part | State |
|---|---|
| App + unit tests | Runs; 7 tests pass |
| kind platform, chart, Argo CD, observability, drills | Runnable with `local/up.sh` |
| Terraform AWS + Cloudflare | Code checked in CI (`fmt`, `validate`, Trivy, Checkov); not applied, to avoid cloud cost |

## Design decisions

- **Silo per tenant (namespace + own key) instead of a shared pool.** Costs a bit more per tenant, but isolation is enforced by the platform, not only by application code, and an enterprise customer can be offboarded by deleting one key.
- **Fail closed on the key.** If the key is missing the tenant is unready rather than serving unencrypted or wrongly decrypted data. Liveness checks only the process, so a revoked key does not cause a restart loop.
- **Tenant hitting its own limit returns 429, not 5xx,** so it does not burn the platform's availability SLO.
- **Keys never in Git.** The Argo CD project refuses to manage Secrets; keys come from Secrets Manager via External Secrets (cloud) or the bootstrap script (local).

See [`SECURITY.md`](SECURITY.md) for the threat model and known gaps.
