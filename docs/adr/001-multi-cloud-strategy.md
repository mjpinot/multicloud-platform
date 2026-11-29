# ADR-001: Multi-Cloud Strategy — AWS Primary, Azure DR, GCP Data/ML

- **Status**: Accepted
- **Date**: 2026-11-28
- **Deciders**: Principal Cloud Architect, CTO, Head of SRE

## Context

We need a platform for a global SaaS product. Options:

1. Single cloud, single region (simplest, cheapest, weakest DR)
2. Single cloud, multi-region (good DR, vendor lock-in)
3. Multi-cloud active/active (highest cost, most complex)
4. Multi-cloud active/passive with role separation (this ADR)

## Decision

**Option 4**: AWS EKS (eu-west-1) for primary workloads, Azure AKS (westeurope)
for EU-sovereignty workloads + warm DR, GCP for data/ML tier (BigQuery, GKE inference).

## Why (the defense)

**Why not fully multi-cloud active/active?** It doubles the operational surface area —
every change must be validated on two CSPs, every outage drill is 2x work, and the
cost of redundant networking (VPN, private peering, transit) is 60-80% of the
single-cloud bill. For a platform with < 50 services, the operational tax exceeds
the resilience benefit.

**Why two clouds at all?** Two reasons that survive scrutiny:
1. **EU data residency**: GDPR + Schrems II makes a US-region-only architecture
   legally risky for EU customer data. Azure West Europe hosts that tier.
2. **Negotiating leverage**: contract renewal pricing improves with a credible
   second-cloud migration path.

**Why GCP separately?** The data/ML team uses BigQuery + Vertex AI, which are
genuinely superior to Redshift/SageMaker for our batch-ML workload. Splitting the
data tier is not lock-in avoidance, it's best-of-breed selection. GCP access is
private-only (no public LBs), reachable via Transit Gateway → Cloud VPN peering.

**On-prem/hybrid**: the existing datacenter runs legacy ERP + latency-sensitive
edge inference for factory-floor IoT. These are integrated via a site-to-site VPN
into AWS Transit Gateway; edge nodes run K3s and are configured by the same Ansible
roles (`ansible/roles/os-hardening`), keeping the operational model unified.

## Trade-offs and consequences

- **Cost**: ~1.3x single-cloud (extra cross-cloud networking, secondary cluster kept warm)
- **Complexity**: two IaC codebases (Terraform handles both; separate state per cloud)
- **SKILL RISK**: platform engineers must know both AWS and Azure. Mitigation: 
  Terraform modules abstract the differences; only the platform team touches cloud-native CLI.
- **DR validation**: quarterly failover drill mandatory (see `docs/dr/disaster-recovery-plan.md`)
