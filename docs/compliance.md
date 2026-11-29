# Compliance Mapping

## CIS Kubernetes Benchmark → platform controls

| CIS Control | Description | Implementation |
|---|---|---|
| CIS K8s 1.2.1 | API server anonymous auth disabled | EKS config: `--anonymous-auth=false` (managed) |
| CIS K8s 2.1 | etcd encrypted at rest | `aws_eks_cluster.encryption_config` (KMS) |
| CIS K8s 4.2.6 | Non-root containers | Kyverno `disallow-root-containers` policy |
| CIS K8s 5.1.3 | Minimal RBAC | Per-workload ServiceAccounts; no default SA automount |
| CIS K8s 5.2.1 | Privileged pods disallowed | Kyverno `disallow-privilege-escalation` policy |
| CIS K8s 5.2.4 | No host network/PID | `restrict-host-namespace` Kyverno policy (not shown above) |
| CIS K8s 5.3 | NetworkPolicy | Default-deny namespace policies + explicit allow |
| CIS K8s 5.7.4 | No default namespace for apps | All workloads in `platform-dev/staging/prod` |

## CIS AWS Benchmark

| CIS AWS | Implementation |
|---|---|
| 2.1.1 Ensure S3 versioning | Terraform state bucket: `versioning { enabled = true }` |
| 2.2.1 EBS encrypted | Node groups: `encrypted = true` on root volume |
| 3.9 VPC Flow Logs | `aws_flow_log` resource in `aws-network` module |
| 4.3 No SSH from 0.0.0.0/0 | Security groups: SSH allowed only from bastion SG |

## SOC2 Type II mapping (abbreviated)

| CC | Control Family | Platform evidence |
|---|---|---|
| CC6.1 | Logical access controls | IRSA/Azure Workload Identity; no shared credentials |
| CC6.2 | Access provisioning | Terraform-managed IAM roles; least-privilege |
| CC7.1 | Threat detection | Defender for Containers (AKS); GuardDuty (AWS) |
| CC7.2 | Security monitoring | Prometheus + Grafana alerts; PagerDuty on-call |
| CC7.3 | Incident response | Runbooks in `docs/runbooks/`; PagerDuty playbooks |
| CC8.1 | Change management | All changes via PR + CI + GitOps; no manual cluster edits |

## Secret handling

- Never in Git (enforced by `gitleaks` CI step in both pipelines)
- Never in container images (Dockerfile scanned by Trivy in CI)
- Never in environment variables from plain ConfigMaps (ESO injects from SecretRef)
- Rotation: Secrets Manager / Key Vault auto-rotate; ESO syncs within 1h
