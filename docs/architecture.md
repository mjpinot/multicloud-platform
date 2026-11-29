# Platform Architecture Overview

This document details the multi-cloud network topology, IP address management (IPAM), synchronous and asynchronous traffic flows, Kubernetes networking model, and core platform design decisions.

---

## Multi-Cloud & Hybrid Topology

The platform follows an **active/passive-by-cloud, role-separated** multi-cloud posture (see [ADR-001](adr/001-multi-cloud-strategy.md)):

```text
                          ┌──────────────────────────────────────────────────────────┐
                          │ AWS eu-west-1 — PRIMARY (VPC 10.10.0.0/16, 3 AZs)        │
                          │                                                          │
   Internet Users ────────┼─► Route 53 (health-check failover)                       │
                          │       │                                                  │
                          │   ALB (Public Subnets, 3 AZs, 1x NAT GW per AZ)          │
                          │       │                                                  │
                          │   EKS v1.32 Private Cluster (Private Subnets, KMS etcd)  │
                          │   ┌────────────────────┐   ┌──────────────────────────┐  │
                          │   │ System Node Group  │   │ Workload Spot Pool       │  │
                          │   │ ON_DEMAND m6i.large│   │ SPOT m6i/m6a/m5/m5a.xl   │  │
                          │   │ (ArgoCD, ESO, OTel)│   │ (frontend, backend, KEDA)│  │
                          │   └────────────────────┘   └──────────────────────────┘  │
                          │   Secrets Manager ◄── ESO (IRSA) ──► CloudWatch (90d)    │
                          └───────────────────────────┬──────────────────────────────┘
                                                      │
                                    AWS Transit Gateway / VPN Gateway
                                                      │
             ┌────────────────────────────────────────┼───────────────────────────────────────┐
             │                                        │                                       │
             ▼                                        ▼                                       ▼
┌────────────────────────────┐         ┌────────────────────────────┐         ┌────────────────────────────┐
│ Azure westeurope — WARM DR │         │ On-Premises DC — HYBRID    │         │ GCP europe-west1 — DATA/ML │
│ VNet 10.20.0.0/16          │         │ CIDR 192.168.100.0/24      │         │ GKE Master 172.16.0.0/28   │
│                            │         │                            │         │                            │
│ • AKS v1.32 Private Cluster│         │ • K3s Factory Edge Nodes   │         │ • GKE Autopilot Inference  │
│ • System: Standard_D2s_v5  │         │ • Legacy ERP (async queue) │         │   (Private endpoint only)  │
│ • Spot: Standard_D4s_v5    │         │ • IoT Gateway              │         │ • BigQuery (EU residency)  │
│ • Key Vault + Workload ID  │         │ • Ansible CIS L1 Hardened  │         │ • Vertex AI & Secret Mgr   │
│ • Defender + Log Analytics │         │ • Validated via Ansible    │         │ • MSK -> Pub/Sub Mirror    │
└────────────────────────────┘         └────────────────────────────┘         └────────────────────────────┘
```

---

## Network & IPAM Allocation Plan

All private address spaces are strictly non-overlapping to permit full-mesh private routing via AWS Transit Gateway, Site-to-Site VPN, and Private Service Connect without NAT translation hacks.

| Cloud / Zone | Region | CIDR Block | Subnet / Pool Breakdown | Defined In |
|---|---|---|---|---|
| **AWS Production VPC** | `eu-west-1` | `10.10.0.0/16` | 3x Private (`cidrsubnet /4, 0..2`), 3x Public (`cidrsubnet /4, 8..10`) | `infra/terraform/envs/prod/main.tf` |
| **Azure Production VNet** | `westeurope` | `10.20.0.0/16` | `aks-nodes` (`10.20.1.0/24`), `private-endpoints` (`10.20.2.0/24`) | `infra/terraform/modules/azure-network/main.tf` |
| **GCP GKE Inference** | `europe-west1-b` | `172.16.0.0/28` | Private GKE Autopilot control plane master CIDR | `infra/terraform/modules/gcp-project/main.tf` |
| **On-Premises DC** | Corporate / Edge | `192.168.100.0/24` | Routed from AWS private route tables via `aws_vpn_gateway` | `infra/terraform/envs/prod/main.tf` |

---

## Request Lifecycles

### 1. Synchronous User Hot Path (Never Crosses Cloud Boundaries)

1. **Edge Routing**: Client sends HTTPS request to Route 53 (health-check failover) -> AWS ALB (public subnets across 3 AZs) -> Kubernetes Gateway API `HTTPRoute` (`frontend-route`).
2. **Frontend Proxy (`platform-frontend`)**: Receives request on port `8080`, mounts secrets injected by External Secrets Operator (`frontend-secrets`), starts/continues an OpenTelemetry span, and logs structured JSON via Pino with `trace_id`.
3. **In-Cluster API Call**: Frontend proxies `/api/*` to `http://platform-backend:8080` over ClusterIP with a strict `3000ms` `AbortSignal.timeout` and propagated trace headers.
4. **Backend API (`platform-backend`)**: Spring Boot handles `/api/v1/products`, accesses AWS services via short-lived STS tokens (IRSA), attaches `X-Trace-Id` to the HTTP response, and emits Logstash ECS-formatted JSON logs.
5. **Telemetry Fan-Out**: Both services export OTLP over HTTP (`:4318`) to the in-cluster **OpenTelemetry Collector**, which runs `memory_limiter`, `batch`, `resourcedetection`, and `tail_sampling` (100% of errors, 100% of traces > 500ms, 5% of nominal traffic) before fanning out to **Tempo** (traces), **Prometheus** (metrics on `:8889`), and **Loki** (logs).

### 2. Asynchronous Cross-Cloud & Hybrid Integration Path

Per [ADR-004](adr/004-sync-vs-async.md), cross-cloud and VPN-traversed dependencies are strictly asynchronous to protect the `200ms` backend p99 SLO:

- **Backend -> GCP ML Tier**: Events publish to Amazon MSK and mirror to GCP Pub/Sub for BigQuery ingestion and Vertex AI / GKE batch scoring.
- **Backend -> On-Premises ERP**: Commands enqueue with a Dead-Letter Queue (DLQ) and idempotent consumers so monthly ERP maintenance windows never degrade API availability.

---

## Kubernetes Networking & Workload Isolation

| Layer | AWS EKS Implementation | Azure AKS Implementation |
|---|---|---|
| **Pod CNI** | AWS VPC CNI (native VPC IPs, zero encapsulation overhead) | Azure CNI Overlay (virtual pod IPs, prevents subnet exhaustion) |
| **Network Policy** | Calico NetworkPolicy addon (default-deny per namespace) | Built-in Calico (default-deny per namespace) |
| **Ingress / Traffic** | Kubernetes Gateway API (replaces deprecated Ingress) | Kubernetes Gateway API + `userDefinedRouting` egress via NGFW |
| **Workload Identity** | OIDC Provider + IRSA (`eks.amazonaws.com/role-arn`) | OIDC Issuer + Azure Workload Identity (`azure.workload.identity/client-id`) |
| **Node Scheduling** | Tainted `system` on-demand pool (`CriticalAddonsOnly=true:NoSchedule`) + `workload-spot` pool | Tainted `system` pool + `workspot` Spot pool (`min_count = 0`, ephemeral OS disk) |
| **High Availability** | `topologySpreadConstraints` (`maxSkew: 1` across zones) + PodDisruptionBudget + HPA | Multi-zone node pools (zones `1`, `2`, `3`) + `max_surge = 33%` |

---

## Summary of Core Architectural Decisions

| Area | Selected Approach | Primary Justification | ADR |
|---|---|---|---|
| **Multi-Cloud Posture** | AWS Primary + Azure Warm DR + GCP Data/ML | Balances GDPR sovereignty & ML capabilities at ~1.3x single-cloud cost | [ADR-001](adr/001-multi-cloud-strategy.md) |
| **Manifest Templating** | Kustomize (first-party) + Helm (third-party charts) | Readable overlay diffs in Git PRs without chart DSL complexity | [ADR-002](adr/002-gitops-tooling.md) |
| **GitOps Sync Policy** | App-of-Apps + Auto-sync/Self-heal + Prod Sync Windows | Eliminates manual `kubectl` drift; Argo Rollouts gates prod safety | [ADR-003](adr/003-app-of-apps.md) |
| **Service Communication** | Sync REST in-cluster; Async queues cross-cloud/VPN | Prevents VPN/cross-cloud RTT from violating 200ms p99 SLO | [ADR-004](adr/004-sync-vs-async.md) |
| **Autoscaling** | HPA + Karpenter (AWS) + Cluster Autoscaler (AKS) + KEDA | ~65% node bin-packing efficiency and backlog-driven batch scaling | [ADR-005](adr/005-autoscaling.md) |
