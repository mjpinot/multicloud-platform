# ADR-001: Multi-Cloud Strategy — AWS Primary, Azure DR, GCP Data/ML

- **Status**: Accepted
- **Date**: 2026-11-28
- **Deciders**: Principal Cloud Architect, CTO, Head of SRE

---

## Context

We need a resilient global platform architecture for a regulated SaaS product. Four options were evaluated:

1. Single cloud, single region (lowest cost, unacceptable regional DR risk)
2. Single cloud, multi-region (strong DR, full vendor lock-in)
3. Multi-cloud active/active (highest resilience, extreme operational and network tax)
4. **Multi-cloud active/passive with role separation (Selected)**

## Decision

Adopt **Option 4**:
- **AWS EKS (`eu-west-1`)**: Primary customer-facing workload cluster.
- **Azure AKS (`westeurope`)**: EU data-residency tier + warm Disaster Recovery failover cluster.
- **GCP (`europe-west1`)**: Private-only Data & ML tier (BigQuery EU + Vertex AI + GKE Autopilot inference).
- **On-Premises Datacenter (`192.168.100.0/24`)**: Legacy ERP + factory-floor K3s edge inference linked via site-to-site VPN into AWS Transit Gateway and hardened using shared Ansible roles (`ansible/roles/os-hardening`).

## Rationale

- **Avoiding Active/Active Tax**: Full active/active multi-cloud doubles testing overhead and inflates networking bills by 60–80%. For a platform with fewer than 50 microservices, the operational complexity outweighs the marginal availability gain.
- **Two Clouds Where Justified**: Satisfies GDPR / Schrems II EU residency requirements in Azure West Europe and preserves commercial leverage during cloud contract renewals.
- **Best-of-Breed Data Tier**: GCP BigQuery and Vertex AI serve batch ML workloads without exposing public load balancers (private peering/VPN only).

## Trade-Offs & Mitigations

| Trade-Off | Mitigation |
|---|---|
| ~1.3x single-cloud infrastructure cost | Scale AKS `workspot` Spot pool to `min_count = 0` until failover or EU workload burst |
| Multi-provider IaC complexity | Separate Terraform remote state per cloud/environment; shared modular conventions |
| Cross-cloud skill risk | Platform team abstracts cloud specifics behind Terraform modules and ESO/OTel standards |
| DR staleness | Mandatory quarterly failover drills tracked in [Disaster Recovery Plan](../dr/disaster-recovery-plan.md) |
