# Migration: from a Heroku-style PaaS to EKS

This is how I would move a SaaS app off a PaaS (Heroku, Render, Vercel
functions) onto the platform in this repo. It's the same pattern I followed when
I led a GCP → AWS migration of 20–50 servers at a previous job: move in small
reversible steps, run both sides in parallel, and cut over with DNS.

## Why move at all

| Driver | On the PaaS | On this platform |
|---|---|---|
| Enterprise isolation | Shared dynos, one app for all customers | Namespace, key, bucket and IAM role per tenant |
| Encryption | Platform-managed, one key | Customer-specific KMS keys, revocable |
| Cost at scale | Price per dyno grows linearly | Bin-packing on nodes, per-tenant cost visible |
| Audit evidence | Limited logs | CloudTrail, EKS audit log, GuardDuty, Loki |

## The app does not change

`app/Procfile` is the "before". The same `app.py` runs in `app/Dockerfile`.
The only contract is environment variables (12-factor): `PORT`, `TENANT_ID`,
`KEY_FILE`. That is what makes the move low-risk.

## Steps

1. **Inventory.** List add-ons (Postgres, Redis, schedulers, log drains), config
   vars, custom domains and their TTLs. Each one gets an AWS equivalent and an owner.
2. **Containerise and test in CI.** Dockerfile, Trivy scan, image signed with cosign.
3. **Build the target** with Terraform (`terraform/aws`) and the tenant chart.
4. **Data.** Postgres: `pg_dump`/`pg_restore` for small databases; for large ones
   AWS DMS with ongoing replication so the cutover window is minutes, not hours.
5. **Parallel run.** Move one internal or friendly tenant first. Compare error
   rate and p95 latency between old and new on the same Grafana dashboard.
6. **Cutover per tenant with DNS.** Lower the Cloudflare record TTL a day before.
   Switch `acme.reflow.example` to the new origin. Because Cloudflare proxies the
   record, the change takes effect in seconds.
7. **Rollback plan.** Keep the PaaS app running and the DB replication reversed
   for 7 days. Rollback = point the DNS record back.
8. **Decommission** only after a full billing cycle without rollback.

## Risks I would watch

- Hidden dependencies on the PaaS (router timeouts, header handling, ephemeral filesystem).
- Connection limits on Postgres once many pods replace a few dynos: add a pooler (PgBouncer / RDS Proxy).
- Egress IPs changing: customers who allowlisted the old IPs must be told in advance.
