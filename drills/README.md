# Failure drills

Run them after `bash local/up.sh`, with `bash local/ui.sh` open in another
terminal. Each write-up follows the same shape: **break → expected → what I
saw → fix → lesson**. Fill in "What I saw" with real output when you run them.

---

## 01 — Cross-tenant access

`bash drills/01-cross-tenant.sh`

**Break.** A pod inside `tenant-acme` calls globex's service directly. Then a
request that does reach globex claims to be acme.

**Expected.**
- Network layer: the call times out. `default-deny-all` blocks acme's egress
  (only DNS is allowed out) and globex only accepts traffic from
  `ingress-nginx` and `monitoring`.
- App layer: HTTP 403 three times, `reflow_cross_tenant_denied_total{tenant="globex"}` = 3,
  and `CrossTenantAccessAttempt` fires.

**What I saw.** _TODO: paste output._

**Lesson.** Two independent layers. If someone ever loosens a NetworkPolicy,
the app still refuses and the attempt becomes an alert, not a silent leak.

---

## 02 — Encryption key revoked

`bash drills/02-key-revoked.sh`

**Break.** globex's key is overwritten (locally). In AWS the equivalent is
`aws kms disable-key` on globex's KMS key.

**Expected.**
- Within 1–2 minutes (kubelet Secret refresh) `/readyz` fails for globex, its
  pods leave the Service, `TenantKeyUnavailable` and `TenantUnavailable` fire.
- acme stays 2/2 ready. Pods are **not** restarted, because liveness only checks
  the process.

**What I saw.** _TODO._

**Fix.** Restore the key → globex is ready again without a restart, and data
written before the drill can still be read.

**Lesson.** This is also how offboarding works: delete one KMS key (after its
30-day waiting period) and that customer's data is unreadable everywhere, backups included.

---

## 03 — Shell in a tenant pod

`bash drills/03-shell-in-pod.sh`

**Break.** `kubectl exec` into an acme pod and `cat` the mounted key.

**Expected.** Falco logs `Shell in tenant container` (WARNING) and
`Tenant key read by cat` (CRITICAL); falcosidekick sends both to Alertmanager.

**What I saw.** _TODO._

**Fix.** Already in place: the `tenant-operator` Role has no `pods/exec`, so
only cluster admins can do this, and every time they do it is an alert.
Check: `kubectl auth can-i create pods/exec -n tenant-acme --as=x --as-group=tenant:acme:admins` → `no`.

**Lesson.** Prevention (RBAC) and detection (Falco) are separate controls; an
auditor will ask for evidence of both.

---

## 04 — Noisy tenant

`bash drills/04-noisy-tenant.sh`

**Break.** globex (standard tier) scales to 10 replicas, then floods its API
for 3 minutes.

**Expected.**
- Only 4 pods run: the quota's `limits.cpu: 1` ÷ 250m per pod. The others fail
  with `exceeded quota` events.
- `TenantRequestSpike` fires for globex. acme's p95 on the dashboard stays flat.
- globex's estimated monthly cost rises on the dashboard while scaled out.

**What I saw.** _TODO._

**Fix.** Scale back and re-enable Argo CD auto-sync (the script does both).
In production, Cloudflare's per-IP rate limit stops the flood before it reaches
the cluster.

**Lesson.** Argo CD self-heal would have reverted the scale-out on its own,
which is why the drill pauses it first. Worth knowing during a real incident too.
