# Platform Architecture Overview

## Multi-Cloud Topology

```
                         ┌──────────────────────────────────────────────────┐
                         │  AWS eu-west-1 (PRIMARY)                         │
                         │                                                  │
  Internet users         │  Route53 (health-check failover)                 │
       │                 │       │                                          │
       └──── HTTPS ─────►│  ALB (public subnets, 3 AZs)                   │
                         │       │                                          │
                         │  EKS (private subnets, 3 AZs)                  │
                         │   ┌─────────┐    ┌──────────┐                  │
                         │   │ System  │    │ Workload │                  │
                         │   │ nodes   │    │ Spot     │                  │
                         │   │(on-dem.)│    │ nodes    │                  │
                         │   └─────────┘    └──────────┘                  │
                         │   Karpenter, Argo CD, ESO, Kyverno, OTel       │
                         │   platform-frontend, platform-backend            │
                         │                                                  │
                         │  AWS Secrets Manager ← ESO ← K8s Secrets       │
                         │  CloudWatch Logs (EKS audit + app logs)         │
                         │  S3 Velero backups, Terraform state             │
                         └────────────────────┬─────────────────────────── ┘
                                              │
                              Transit Gateway (site-to-site VPN)
                                              │
           ┌──────────────────────────────────┼──────────────────────────────┐
           │                                  │                              │
           ▼                                  ▼                              ▼
  ┌──────────────────────┐         ┌──────────────────────┐       ┌──────────────────┐
  │ Azure westeurope (DR)│         │  On-Premises DC      │       │ GCP europe-west1 │
  │                      │         │                      │       │  (Data/ML tier)  │
  │  AKS (private)       │         │  K3s edge nodes      │       │                  │
  │  Azure Key Vault     │         │  Legacy ERP          │       │  BigQuery        │
  │  Azure Monitor       │         │  IoT gateway         │       │  Vertex AI       │
  │                      │         │  Ansible-hardened    │       │  GKE inference   │
  └──────────────────────┘         └──────────────────────┘       └──────────────────┘
  VNet Peering ◄────────────────────────────────────────────────► VPN / Private Service Connect
```

## Request lifecycle (happy path)

1. Client → Route53 → ALB → Gateway API HTTPRoute → frontend pod (EKS)
2. Frontend pod → ESO-injected secrets mounted; traces propagated via W3C traceparent header
3. Frontend → backend via ClusterIP Service (never crosses cloud boundary on the hot path)
4. Backend → AWS Secrets Manager (IRSA, temporary STS tokens, no long-lived credentials)
5. Backend response → frontend → client
6. All spans → OTel Collector → Tempo (traces) + Loki (logs) + Prometheus (metrics)

## CI/CD flow

```
dev push → PR
    └─► GitHub Actions (path filter: apps/frontend/**)
            lint → test → docker build + scan (Trivy) → push GHCR
            → Cosign sign (keyless OIDC) → SBOM attached
            → kustomize edit set image → commit [skip ci] → push gitops dir
                                             ↓
                                    Argo CD detects diff
                                             ↓
                              platform-dev  ←─── auto-sync (immediate)
                              platform-staging ←─── auto-sync (immediate)
                              platform-prod ←─── auto-sync → Argo Rollouts canary
                                                           → 10% → 25% → 50% → 100%
                                                           → AnalysisTemplate (Prometheus SLO check)
                                                           → auto-rollback on SLO breach
```

## Networking: CNI and Network Policies

- AWS EKS: VPC CNI (native pod IPs, no overlay overhead) + Calico NetworkPolicy addon
- Azure AKS: Azure CNI Overlay + built-in Calico
- Network policies are **default-deny** per namespace; explicit allow rules per service
- All ingress uses Gateway API (Envoy Gateway / Nginx GWAPI implementation) —
  not classic Ingress, which is deprecated in favour of Gateway API

## Key design decisions summary (see docs/adr/ for full reasoning)

| Decision | Choice | Why |
|---|---|---|
| Cloud strategy | AWS primary + Azure DR + GCP data | EU sovereignty + best-of-breed data tier |
| Container runtime | containerd (bottlerocket on EKS) | Minimal attack surface, no dockerd |
| Node scaling (AWS) | Karpenter | Better bin-packing, native spot handling |
| Templating | Kustomize (apps) + Helm (charts) | Diffs-not-templates for owned code |
| Secrets | ESO + Secrets Manager/Key Vault | No plaintext in Git, rotation-ready |
| Policy engine | Kyverno | Native YAML, mutate + validate, lower Rego burden |
| Tracing | OTel → Tempo | Vendor-neutral, can switch backend |
| Progressive delivery | Argo Rollouts canary | Cost-efficient, SLO-gated automated rollback |
