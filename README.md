# Multi-Cloud Platform — Reference Architecture

A production-grade, multi-cloud and hybrid-ready platform blueprint running a polyglot
application (Node.js frontend + Java Spring Boot backend), designed as a Senior Cloud
Architect / DevOps interview reference.

## Design in one paragraph

Primary workloads run on AWS EKS (region `eu-west-1`) and Azure AKS (region `westeurope`)
in an active/active-by-region, active/passive-by-cloud posture: EKS serves customer
traffic, AKS serves EU-sovereignty-required workloads and acts as warm DR, and a GCP
project hosts the data/ML tier (BigQuery + GKE inference clusters) reachable only through
private connectivity. An on-premises datacenter extends the network via site-to-site VPN
into an AWS Transit Gateway hub. Delivery is pull-based GitOps (Argo CD), CI builds and
signs images, and a separate GitOps repo holds desired state — never credentials.

## Pillar map

| Pillar | Where |
|---|---|
| Cloud architecture (AWS/Azure/GCP/hybrid) | `infra/terraform/`, `docs/architecture.md` |
| Kubernetes (EKS/AKS, scaling, networking) | `infra/terraform/modules/`, `k8s/`, `gitops/apps/` |
| DevOps (CI + GitOps) | `.github/workflows/`, `gitops/` |
| IaC (Terraform + Ansible) | `infra/`, `ansible/` |
| Reliability (SRE/observability/DR) | `docs/slo/`, `docs/runbooks/`, `docs/dr/`, `k8s/observability/` |
| Security (IAM, secrets, policy, compliance) | `infra/terraform/modules/aws-irsa`, `k8s/policies/`, `docs/compliance.md` |
| ADRs | `docs/adr/` |

## Delivery flow

```
PR ──► CI (test, build, scan, SBOM, sign) ──► PR to gitops repo
     (app repo, OIDC to cloud, no static keys)    │
                                                Argo CD pulls
                                     dev ─► staging ─► prod
                                     (Kustomize overlays, Argo Rollouts canary)
```

## Repository layout

- `apps/frontend` — Node.js/Express web tier (structured JSON logs, probes, OTel)
- `apps/backend` — Java Spring Boot API (Actuator probes, OTel, structured logs)
- `.github/workflows` — CI for both services + image promotion pipeline
- `gitops` — Argo CD bootstrap (App-of-Apps), per-env Kustomize overlays
- `infra/terraform` — modules (AWS, Azure, GCP) + env stacks + backend state config
- `ansible` — OS hardening, bastion, post-provision validation roles
- `k8s` — Argo Rollouts analysis templates, Kyverno policies, ESO, observability
- `docs` — ADRs, runbooks, SLI/SLO definitions, DR plan, compliance mapping

Read `docs/architecture.md` first, then `docs/adr/` for the reasoning behind every choice.
