# Security notes

## Threat model (short)

| Threat | Mitigation in this repo |
|---|---|
| One tenant reads another tenant's data | NetworkPolicy default-deny, per-tenant IAM/KMS/bucket, app-level tenant check (drill 01) |
| Stolen database or bucket copy | Data encrypted with the tenant's own key; useless without it |
| Compromised container | Non-root, read-only root FS, all capabilities dropped, seccomp, no service-account token, no egress except DNS; Falco detects shells and key reads (drill 03) |
| Malicious or vulnerable image | Trivy gate in CI, Dependabot, images signed with cosign keyless |
| Leaked credentials in Git | Trivy secret scan; Argo CD project refuses to manage Secrets |
| Noisy or abusive tenant | ResourceQuota/LimitRange per tier, Cloudflare WAF and rate limiting (drill 04) |
| Account-level compromise | GuardDuty, CloudTrail with log file validation, IMDSv2 hop limit 1 |
| Direct access to origin, bypassing the WAF | Ingress accepts only Cloudflare IP ranges; DNS records are proxied |

## Known gaps / next steps

- GitHub Actions are pinned to version tags, not commit SHAs. Next step: pin them with
  [pinact](https://github.com/suzuki-shunsuke/pinact) and let Dependabot update the SHAs.
- The base image is pinned by tag; pin it by digest (see the Dockerfile comment).
- Image signatures are created but not yet **verified** at admission. Next step:
  a Kyverno or `ValidatingAdmissionPolicy` + policy-controller rule that only admits signed images.
- `X-Tenant-ID` stands in for real authentication. In production the tenant comes
  from a verified token claim (OIDC), never from a header the client controls.
- No WAF managed rulesets (OWASP) are enabled, only custom rules.

## Reporting

This is a demo project. If you spot something, open an issue.
