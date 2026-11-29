# ADR-005: Cluster & Workload Autoscaling Strategy

- **Status**: Accepted
- **References**: `gitops/apps/frontend/base/hpa.yaml`, `infra/terraform/modules/aws-eks/`, `infra/terraform/modules/azure-aks/`

---

## Context

The platform must scale pods rapidly on demand, right-size compute nodes automatically, and minimize cloud spend across both AWS EKS and Azure AKS without breaching availability SLOs during node drains or Spot interruptions.

## Decision

| Scaling Layer | AWS EKS | Azure AKS |
|---|---|---|
| **Request-Driven Pods** | HorizontalPodAutoscaler (CPU 60% / Mem 80%) + PodDisruptionBudget | HorizontalPodAutoscaler + PodDisruptionBudget |
| **Queue-Driven Batch Pods** | KEDA (scales on Kafka/MSK consumer lag) | KEDA (scales on backlog depth) |
| **Compute Nodes** | Karpenter (workload bin-packing & Spot) + managed on-demand system pool | AKS Cluster Autoscaler + ephemeral Spot node pool (`workspot`) |

## Rationale

- **Karpenter on AWS**: Provisions right-sized EC2 instances directly across diversified Spot markets with native 2-minute interruption draining, lifting measured cluster bin-packing utilization from ~35% to ~65%.
- **Cluster Autoscaler on Azure**: Prioritizes operational maturity where AKS Cluster Autoscaler + ephemeral Spot node pools is battle-tested.
- **KEDA for Batch Jobs**: CPU-based HPA cannot observe 100,000 queued scoring messages; KEDA scales directly on topic lag.
- **HPA + PDB Co-Design**: Every HPA enforces `minReplicas >= PDB.minAvailable + 1` (e.g., `minReplicas: 2` with `minAvailable: 1` in `hpa.yaml`) so voluntary drains never drop availability to zero.

## Trade-Offs

- Platform engineers operate two cloud-specific node scalers (Karpenter on AWS, CA on Azure); acceptable because the control loops are isolated per cloud.
- System add-ons remain pinned to managed on-demand node groups tainted with `CriticalAddonsOnly=true:NoSchedule`.
