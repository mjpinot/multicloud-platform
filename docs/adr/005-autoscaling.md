# ADR-005: Cluster Autoscaling Strategy — Node Groups + KEDA

- **Status**: Accepted

## Context

Workload scaling needs: (a) pods scale on demand, (b) nodes scale to fit pods,
(c) cost minimised. Options: HPA+Cluster Autoscaler, HPA+Karpenter, KEDA for
event-driven, mixed.

## Decision

- **HPA** (per-service, CPU/memory based) for request-driven pods
- **Karpenter** on AWS EKS for node scaling (replacing managed node groups for workloads)
- **Cluster Autoscaler** on Azure AKS (Karpenter Azure support is newer; CA is battle-tested there)
- **KEDA** for queue-driven scale (batch jobs consuming from MSK/Pub/Sub)

## Why

**Karpenter over Cluster Autoscaler (AWS):**
- CA works within pre-defined node groups; Karpenter provisions right-sized
  EC2 instances directly, choosing from the full spot/on-demand market each time
- Bin-packing efficiency: our measured node utilisation went from ~35% (node groups)
  to ~65% (Karpenter), a direct infra cost reduction
- Native spot handling: 2-minute interruption → drain + reschedule built in

**Why CA on Azure anyway:** Karpenter's Azure provider (Cloud Provider Azure) is
younger; AKS cluster-autoscaler + ephemeral-spot node pools is the boring, proven
choice. Multi-cloud principle: choose the boring option when the novel one's
ecosystem maturity is uneven across clouds.

**KEDA rationale:** HPA can't see queue depth. Our nightly scoring jobs are
triggered by Kafka topic lag; scaling pods on CPU while 100k messages wait is
useless. KEDA scales on the actual backlog metric.

**PDB co-design:** every service with an HPA also gets a PDB. Without one, a
node drain during peak can take availability to zero. `minAvailable` is set so
that HPA min replicas ≥ PDB minAvailable + 1.

## Trade-offs

- Two node-scaling solutions to operate (Karpenter + CA); acceptable because
  they're cloud-specific and don't interact
- Karpenter requires a deliberate migration (drain node groups); we kept the
  system node group managed as a stable fallback
