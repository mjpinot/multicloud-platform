# Security & Compliance Mapping

This compliance matrix maps **CIS Kubernetes Benchmark**, **CIS AWS Foundations**, **CIS Linux Server Level 1**, and **SOC 2 Type II Trust Services Criteria** directly to verifiable Infrastructure-as-Code and Kubernetes manifests in this repository. Each control explicitly tracks whether it is **Implemented in Repo** or a **Planned Target Control**.

---

## 1. CIS Kubernetes Benchmark Controls

| CIS Control | Requirement | Platform Control & Evidence Path | Status |
|---|---|---|---|
| **CIS K8s 1.2.1** | Disable anonymous API auth | Managed EKS & private AKS AD-backed RBAC (`modules/aws-eks/main.tf`, `modules/azure-aks/main.tf`) | Implemented |
| **CIS K8s 2.1** | Encrypt etcd secrets at rest | `aws_eks_cluster.encryption_config` with rotating KMS key (`envs/prod/main.tf`) | Implemented |
| **CIS K8s 5.1.3** | Minimal RBAC & dedicated SAs | Dedicated `frontend` ServiceAccount per workload with IRSA / Workload Identity (`gitops/apps/frontend/base/serviceaccount.yaml`) | Implemented |
| **CIS K8s 5.2.1** | Disallow privilege escalation | Kyverno ClusterPolicy `disallow-privilege-escalation` + container `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]` (`k8s/policies/restrict-root.yaml`) | Implemented |
| **CIS K8s 5.2.6** | Disallow root containers | Kyverno ClusterPolicy `disallow-root-containers` (`runAsNonRoot: true`, UID `> 0`) + non-root UID `1001` Dockerfiles | Implemented |
| **CIS K8s 5.2.x** | Read-only root filesystem | Kyverno ClusterPolicy `require-readonly-rootfs` in `platform-prod` + `emptyDir` at `/tmp` (`k8s/policies/restrict-root.yaml`) | Implemented |
| **CIS K8s 5.2.4** | Restrict hostNetwork / hostPID | Target Kyverno `restrict-host-namespace` ClusterPolicy | Planned |
| **CIS K8s 5.3.2** | Default-deny NetworkPolicies | Calico enabled on EKS & AKS; per-namespace default-deny manifests to be added per service overlay | Partial |
| **CIS K8s 5.7.4** | Avoid `default` namespace | Workloads isolated in `platform-dev`, `platform-staging`, `platform-prod` | Implemented |

---

## 2. CIS AWS & Azure Infrastructure Controls

| Benchmark | Requirement | Implementation & Evidence | Status |
|---|---|---|---|
| **CIS AWS 2.1.1** | S3 state versioning & encryption | `encrypt = true` on S3 backend (`envs/prod/main.tf`); enable S3 versioning + CRR during state bootstrap | Implemented |
| **CIS AWS 3.9** | VPC Flow Logs enabled | `aws_flow_log` (`traffic_type = "ALL"`) -> CloudWatch Log Group with `90`-day retention (`modules/aws-network/main.tf`) | Implemented |
| **CIS AWS 3.x** | Private EKS API & 90d audit logs | `endpoint_public_access = false`, all 5 EKS log streams enabled with `90`-day retention (`modules/aws-eks/main.tf`) | Implemented |
| **CIS Azure** | Container threat detection & logs | `microsoft_defender` + `oms_agent` -> Log Analytics Workspace (`90`-day retention) (`modules/azure-aks/main.tf`) | Implemented |
| **CIS Linux L1** | Edge OS hardening | `ansible/roles/os-hardening` + `ansible/roles/validate` (auditd, sysctl, SSH, pwquality, fail2ban, umask 027) | Implemented |

---

## 3. SOC 2 Type II Trust Services Criteria

| Criteria | Control Family | Platform Evidence |
|---|---|---|
| **CC6.1** | Logical Access Controls | Short-lived OIDC tokens via AWS IRSA (`modules/aws-irsa`) and Azure Workload Identity; zero static cloud keys in CI or pods |
| **CC6.2** | Access Provisioning | All IAM roles, policies, and Azure AD RBAC bindings managed declaratively in Terraform PRs |
| **CC6.6** | Supply Chain & Boundary Protection | Trivy HIGH/CRITICAL CI gate, SLSA provenance + SPDX SBOM, Cosign keyless signing, Kyverno `verify-image-signatures` digest pinning |
| **CC7.1** | Threat & Anomaly Detection | Microsoft Defender for Containers (AKS), AWS GuardDuty (account baseline), Kyverno admission enforcement |
| **CC7.2** | Security & Operational Monitoring | OpenTelemetry Collector -> Prometheus/Loki/Tempo; SLO burn-rate alerts wired to PagerDuty |
| **CC7.3** | Incident Response | Standardized operational runbooks (`docs/runbooks/`) and quarterly DR/chaos drills (`docs/dr/`) |
| **CC8.1** | Change Management | Mandatory PR review, CI checks, immutable SHA tags, and Argo CD `selfHeal: true` preventing manual cluster mutations |

---

## 4. Secrets Governance

- **External Secrets Operator (ESO)**: `k8s/platform/external-secrets/cluster-secret-store.yaml` configures `aws-secretsmanager` (via IRSA) and `azure-keyvault` (via Workload Identity) with `refreshInterval: 1h` and `deletionPolicy: Retain`.
- **Container Scanning**: Trivy scans built images in both `.github/workflows/frontend-ci.yaml` and `backend-ci.yaml` and blocks pushes on `HIGH` / `CRITICAL` findings.
- **Git Secret Scanning (Recommended Addition)**: Add a `gitleaks/gitleaks-action` job to both CI workflows to enforce zero-secrets-in-Git automatically on every PR.
