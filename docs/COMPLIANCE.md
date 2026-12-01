# Controls and audit evidence

Auditors ask two questions about every control: **is it designed correctly**
and **can you show it worked during the period**. In a previous role I
collected this evidence for yearly regulatory audits covering AWS and
on-premises systems. This table is how I would prepare for an ISO 27001 or
SOC 2 audit on this platform.

| Control | ISO 27001:2022 (Annex A) | SOC 2 | Where it is implemented | Evidence to hand over |
|---|---|---|---|---|
| Tenant data separation | 8.3 Information access restriction, 8.22 Segregation of networks | CC6.1 | NetworkPolicies, per-tenant IAM role and bucket policy | Drill 01 output, rendered policies, IAM policy JSON |
| Encryption at rest | 8.24 Use of cryptography | CC6.1, C1.1 | Per-tenant KMS key; app-level encryption; RDS + EKS secrets encryption | `terraform output tenants`, KMS key rotation status |
| Encryption in transit | 8.24 | CC6.7 | Cloudflare strict TLS, TLS 1.2+, `rds.force_ssl`, S3 deny non-TLS | Zone settings, parameter group, bucket policy |
| Key management and revocation | 8.24 | CC6.1 | KMS rotation, 30-day deletion window, drill 02 | Drill 02 output, CloudTrail `DisableKey` events |
| Least privilege | 5.15 Access control, 8.2 Privileged access rights | CC6.1, CC6.3 | Tenant Role without Secrets / exec; IRSA scoped to own resources; Argo CD project | `kubectl auth can-i` results, IAM policies |
| Logging | 8.15 Logging | CC7.2 | CloudTrail (log file validation), EKS audit log, Loki | Trail config, sample log queries |
| Threat detection and monitoring | 8.16 Monitoring activities | CC7.2, CC7.3 | GuardDuty, Falco, Prometheus security alerts | Alert rules, drill 03 output, finding history |
| Vulnerability management | 8.8 Management of technical vulnerabilities | CC7.1 | Trivy image/IaC scans gate CI, Dependabot | CI run history, Dependabot PRs |
| Secure development and change | 8.25 Secure development life cycle, 8.32 Change management | CC8.1 | PR + CI checks, GitOps (Git is the audit trail), signed images | Merged PRs, Argo CD sync history, cosign signatures |
| Capacity and availability | 8.6 Capacity management, 8.14 Redundancy | A1.1, A1.2 | Quotas, SLO alerts, Multi-AZ option, backups 7 days | Dashboard screenshots, drill 04, RDS backup config |
| Configuration as code | 8.9 Configuration management | CC8.1 | Terraform, Helm, Argo CD | Git history, `terraform plan` with no drift |

## Known gaps (would be next)

- No formal incident-response runbook beyond the drill write-ups.
- Backups are not restore-tested automatically; a monthly restore job should prove RPO/RTO.
- Access reviews (who is in each tenant admin group) are not automated.
