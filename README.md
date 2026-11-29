# Multi-Cloud Platform — Reference Architecture

A production-grade, multi-cloud and hybrid-ready platform engineering blueprint running a polyglot microservice stack (**Node.js 22 / Express** frontend + **Java 21 / Spring Boot** backend) across **AWS EKS**, **Azure AKS**, **GCP Data/ML**, and **Ansible-hardened on-premises K3s edge nodes**.

---

## Executive Summary

Primary customer workloads run on **AWS EKS** (`eu-west-1`, `10.10.0.0/16`) behind Route 53 and a 3-AZ Application Load Balancer. **Azure AKS** (`westeurope`, `10.20.0.0/16`) hosts EU-sovereignty workloads and operates as a warm Disaster Recovery peer. A dedicated **GCP** project (`europe-west1`) provides the private Data & ML tier (BigQuery EU + GKE Autopilot inference), while an **on-premises datacenter** (`192.168.100.0/24`) connects over site-to-site VPN to AWS Transit Gateway for legacy ERP integration and factory-floor K3s edge inference.

Software delivery is strictly **pull-based GitOps** with Argo CD (App-of-Apps) and Kustomize overlays. GitHub Actions compiles, tests, builds multi-stage containers, attaches SLSA provenance and SPDX SBOMs, gates on Trivy HIGH/CRITICAL CVEs, signs images via keyless Sigstore Cosign, and updates GitOps manifests. Production deployments roll out progressively via **Argo Rollouts** canary analysis against Prometheus SLO queries.

---

## Architecture Pillars & Documentation Map

| Pillar | Scope | Source Directories | Documentation |
|---|---|---|---|
| **Cloud & Hybrid Topology** | AWS primary, Azure warm DR, GCP ML tier, On-Prem VPN | `infra/terraform/` | [Architecture Overview](docs/architecture.md) |
| **Infrastructure as Code** | Modular Terraform (AWS/Azure/GCP) + remote state | `infra/terraform/modules/`, `envs/prod/` | [Terraform Reference](docs/terraform-reference.md) |
| **Configuration Management** | CIS Level 1 Linux hardening & post-run validation | `ansible/` | [Ansible Hardening Guide](docs/ansible-hardening.md) |
| **Polyglot Applications** | Node.js 22 frontend proxy & Java 21 Spring Boot API | `apps/frontend/`, `apps/backend/` | [API & Observability Reference](docs/api-reference.md) |
| **CI/CD & GitOps Delivery** | OIDC CI, Trivy/Cosign supply chain, Argo CD & Rollouts | `.github/workflows/`, `gitops/`, `k8s/platform/` | [CI/CD & GitOps Guide](docs/ci-cd.md) |
| **Security & Compliance** | IRSA, Workload Identity, ESO, Kyverno, CIS & SOC 2 | `k8s/policies/`, `k8s/platform/external-secrets/` | [Compliance Mapping](docs/compliance.md) |
| **SRE & Disaster Recovery** | SLI/SLO burn rates, PagerDuty runbooks, RTO/RPO drills | `k8s/observability/`, `docs/slo/`, `docs/dr/` | [SLOs](docs/slo/slo-definitions.md) / [DR Plan](docs/dr/disaster-recovery-plan.md) / [Runbook](docs/runbooks/frontend-high-error-rate.md) |
| **Decision History** | Trade-offs behind multi-cloud, Kustomize, sync & scaling | `docs/adr/` | [ADR-001](docs/adr/001-multi-cloud-strategy.md) – [ADR-005](docs/adr/005-autoscaling.md) |

---

## End-to-End Delivery Flow

```text
Developer PR ──► GitHub Actions (path-filtered: apps/frontend/** or apps/backend/**)
                    ├─ Lint & Unit Tests (Node --test / Maven verify + JaCoCo >= 70%)
                    ├─ Docker Buildx (multi-stage, registry cache, SLSA provenance, SPDX SBOM)
                    ├─ Trivy Image Scan (fails on HIGH/CRITICAL, uploads SARIF)
                    ├─ Cosign Keyless Sign (GitHub OIDC -> Sigstore Fulcio & Rekor)
                    └─ Kustomize Image Bump -> commit [skip ci] -> gitops/ overlays
                                                   │
                                      Argo CD Pulls Desired State
                                                   │
                 platform-dev (auto) ──► platform-staging (auto) ──► platform-prod
                                                                       ├─ Kyverno verifies Cosign signature
                                                                       └─ Argo Rollouts Canary (10% -> 25% -> 50% -> 100%)
                                                                          gated by Prometheus SLO AnalysisTemplate
```

---

## Quick Start (Local Development)

### Prerequisites

| Tool | Required Version | Purpose |
|---|---|---|
| **Node.js** | `>= 22.0` | Run and test `apps/frontend` |
| **Java JDK (Temurin)** | `21` | Build and test `apps/backend` |
| **Terraform** | `>= 1.9` | Provision AWS, Azure, and GCP stacks |
| **Docker (Buildx)** | `>= 24.0` | Multi-stage container builds |
| **kubectl & kustomize** | `>= 1.32` | Inspect and render Kubernetes manifests |
| **Ansible Core** | `>= 2.16` | Edge node OS hardening & validation |

### Run Services Locally

```bash
# 1. Start the Java Spring Boot backend (port 8080, or override PORT=8081)
cd apps/backend
PORT=8081 SPRING_PROFILES_ACTIVE=dev ./mvnw spring-boot:run

# 2. Start the Node.js frontend pointing to the local backend
cd apps/frontend
npm ci
PORT=8080 API_UPSTREAM=http://localhost:8081 npm run dev

# 3. Verify health probes & API proxy
curl -s http://localhost:8080/healthz
curl -s http://localhost:8080/api/v1/products
```

See [Getting Started Guide](docs/getting-started.md) for Terraform bootstrap, Argo CD initialization, and Ansible execution steps.

---

## Service Endpoints & Probes

| Service | Port | Endpoint | Method | Purpose |
|---|---|---|---|---|
| **platform-frontend** | `8080` | `/` | `GET` | Service identity and `APP_VERSION` metadata |
| **platform-frontend** | `8080` | `/api/*` | `ALL` | Reverse proxy to `API_UPSTREAM` with W3C/B3 trace injection (3s timeout) |
| **platform-frontend** | `8080` | `/healthz` | `GET` | Kubernetes liveness probe (process alive, zero dependency checks) |
| **platform-frontend** | `8080` | `/readyz` | `GET` | Kubernetes readiness probe (returns `503` immediately on `SIGTERM`) |
| **platform-frontend** | `8080` | `/started` | `GET` | Kubernetes startup probe (returns `200` once HTTP listener binds) |
| **platform-backend** | `8080` | `/api/v1/products` | `GET` | Paginated product catalog (`page`, `size`); sets `X-Trace-Id` header |
| **platform-backend** | `8080` | `/api/v1/products/{id}` | `GET` | Retrieve single product or `404` |
| **platform-backend** | `8080` | `/api/v1/products` | `POST` | Create product resource (returns `201 Created`) |
| **platform-backend** | `8080` | `/actuator/health/liveness` | `GET` | Spring Boot Actuator liveness state |
| **platform-backend** | `8080` | `/actuator/health/readiness` | `GET` | Spring Boot Actuator readiness state |
| **platform-backend** | `8080` | `/actuator/prometheus` | `GET` | Prometheus metrics scrape target |

---

## Repository Structure

```text
multicloud-platform/
├── .github/workflows/          # Path-filtered CI/CD pipelines (Node 22 + Java 21)
├── ansible/                    # CIS Level 1 OS hardening & post-provision validation
│   ├── playbooks/              #   harden-edge-nodes.yaml
│   └── roles/                  #   os-hardening/, validate/
├── apps/
│   ├── backend/                # Spring Boot API (layered-jar Dockerfile, OTel, Logstash JSON)
│   └── frontend/               # Express web tier (Pino JSON logs, OTel SDK, probes)
├── docs/                       # Architecture, compliance, ADRs, SLOs, DR plan, runbooks
├── gitops/
│   ├── apps/frontend/          # Kustomize base + dev/prod overlays (Argo Rollouts)
│   └── bootstrap/              # Argo CD App-of-Apps root & child Application specs
├── infra/terraform/
│   ├── envs/prod/              # Production multi-cloud root module (AWS + Azure)
│   └── modules/                # aws-network, aws-eks, aws-irsa, azure-network, azure-aks, gcp-project
└── k8s/
    ├── observability/          # OpenTelemetry Collector (tail-sampling -> Tempo/Loki/Prom)
    ├── platform/               # Argo Rollouts AnalysisTemplates & ESO ClusterSecretStores
    └── policies/               # Kyverno supply-chain (Cosign) & Pod Security policies
```

---

## Customization Checklist (Before Deploying to Your Org)

This repository uses placeholder identifiers in several manifests that **must** be updated when adopting or forking:

1. **GitOps Repository URLs**: Replace `https://github.com/acme/platform.git` with your repository URL in `gitops/bootstrap/app-of-apps.yaml` and `gitops/bootstrap/apps/frontend-dev.yaml`.
2. **Container Registry & Cosign Subject**: Replace `ghcr.io/acme/platform-*` and the OIDC subject `https://github.com/acme/platform/...` in `k8s/policies/image-verify.yaml`, `gitops/apps/frontend/base/deployment.yaml`, and `gitops/apps/frontend/overlays/*/kustomization.yaml`.
3. **Terraform State Backend**: Update the S3 bucket (`acme-tf-state-prod`) and DynamoDB lock table (`acme-tf-locks-prod`) in `infra/terraform/envs/prod/main.tf`.
4. **Azure Key Vault URL**: Update `https://platform-prod-kv.vault.azure.net` in `k8s/platform/external-secrets/cluster-secret-store.yaml`.
5. **Missing Reference Overlays**: Before running CI promotion or `kustomize build`, create the referenced patch stubs (`resources-patch.yaml`, `serviceaccount-patch.yaml`, and `gitops/apps/backend/overlays/`) detailed in [Getting Started](docs/getting-started.md).

---

## Contributing & License

Architectural changes require an ADR under `docs/adr/` before modifying infrastructure modules. See [CONTRIBUTING.md](CONTRIBUTING.md) for PR conventions, local validation commands, and GitOps promotion rules.
