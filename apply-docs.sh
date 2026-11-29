#!/usr/bin/env bash
# Apply improved documentation suite to mjpinot/multicloud-platform
# Usage: run from the root directory of your local multicloud-platform clone:
#   bash apply-docs.sh
set -euo pipefail

echo "Applying improved documentation files to $(pwd)..."

cat <<'EOF_README' > "README.md"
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
EOF_README
echo "  wrote README.md"

mkdir -p "docs"
cat <<'EOF_GETTING_STARTED' > "docs/getting-started.md"
# Getting Started & Platform Bootstrap

This guide walks through running the polyglot services locally, provisioning the multi-cloud infrastructure with Terraform, bootstrapping Argo CD, and hardening hybrid edge hosts with Ansible.

---

## 1. Local Application Development

Both microservices listen on port `8080` by default. When running both on the same workstation, override `PORT` on the backend and point `API_UPSTREAM` from the frontend to it.

### Backend (Java 21 / Spring Boot)

```bash
cd apps/backend

# Run unit tests and generate JaCoCo coverage report (CI requires >= 70%)
./mvnw -B verify -Pcoverage

# Run locally with human-readable console logs (dev Spring profile)
PORT=8081 SPRING_PROFILES_ACTIVE=dev ./mvnw spring-boot:run
```

Verify the backend is healthy:

```bash
curl -s http://localhost:8081/actuator/health/liveness
curl -s http://localhost:8081/actuator/health/readiness
curl -s -i http://localhost:8081/api/v1/products
```

### Frontend (Node.js 22 / Express)

```bash
cd apps/frontend

# Install exact lockfile dependencies
npm ci

# Lint and run native Node test suite
npm run lint
npm test

# Start watch server connected to local backend
PORT=8080 API_UPSTREAM=http://localhost:8081 APP_VERSION=dev-local npm run dev
```

> Note: `apps/frontend/test/server.test.js` sends a live HTTP request to `http://localhost:8080/healthz`. Ensure the server is running before executing `npm test`, or start it in a background shell.

---

## 2. Container Builds (Local Verification)

Both Dockerfiles use BuildKit features (cache mounts, multi-stage builds, non-root UID `1001`).

```bash
# Build frontend image (Node 22 Alpine, preloads OTel via NODE_OPTIONS)
docker build -t platform-frontend:local apps/frontend

# Build backend layered-jar image (Eclipse Temurin 21 JRE Alpine)
DOCKER_BUILDKIT=1 docker build -t platform-backend:local apps/backend
```

---

## 3. Infrastructure Provisioning (Terraform)

### Remote State Prerequisites

`infra/terraform/envs/prod/main.tf` expects an encrypted, versioned S3 bucket and a DynamoDB lock table:

```bash
# Example one-time state bootstrap (eu-west-1)
aws s3api create-bucket \
  --bucket acme-tf-state-prod \
  --region eu-west-1 \
  --create-bucket-configuration LocationConstraint=eu-west-1

aws s3api put-bucket-versioning \
  --bucket acme-tf-state-prod \
  --versioning-configuration Status=Enabled

aws dynamodb create-table \
  --table-name acme-tf-locks-prod \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region eu-west-1
```

### Initialize & Plan Production Stack

```bash
cd infra/terraform/envs/prod

export TF_VAR_azure_subscription_id="<your-azure-subscription-id>"
export TF_VAR_azure_resource_group="platform-prod-rg"
export TF_VAR_azure_subnet_id="<aks-nodes-subnet-id>"
export TF_VAR_azure_tenant_id="<your-azure-ad-tenant-id>"

terraform init
terraform validate
terraform plan -out=tfplan
```

> Security Note: The production EKS cluster sets `public_api_access = false` and AKS sets `private_cluster = true`. Execute `kubectl` and `helm` commands from your VPN-connected bastion host or private CI runner.

---

## 4. Platform Add-Ons & GitOps Bootstrap

Once cluster connectivity is established, install the core platform CRDs and bootstrap the Argo CD App-of-Apps root:

```bash
# 1. Apply cluster-wide security & observability policies
kubectl apply -f k8s/policies/restrict-root.yaml
kubectl apply -f k8s/policies/image-verify.yaml
kubectl apply -f k8s/observability/otel-collector.yaml

# 2. Configure External Secrets Operator stores (AWS IRSA / Azure Workload Identity)
kubectl apply -f k8s/platform/external-secrets/cluster-secret-store.yaml

# 3. Apply Argo Rollouts Prometheus AnalysisTemplate
kubectl apply -f k8s/platform/argo-rollouts/analysis-templates.yaml

# 4. Bootstrap Argo CD App-of-Apps (one-time manual apply; Git-driven thereafter)
kubectl apply -f gitops/bootstrap/app-of-apps.yaml
```

### Required Overlay Patch Stubs

Two Kustomize overlays reference environment-specific patch files that should be populated with your account IDs before running `kustomize build`:

**`gitops/apps/frontend/overlays/dev/resources-patch.yaml`**

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: frontend
spec:
  template:
    spec:
      containers:
        - name: frontend
          resources:
            requests:
              cpu: 50m
              memory: 64Mi
            limits:
              memory: 128Mi
```

**`gitops/apps/frontend/overlays/prod/serviceaccount-patch.yaml`**

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: frontend
  annotations:
    eks.amazonaws.com/role-arn: "arn:aws:iam::<AWS_ACCOUNT_ID>:role/platform-prod-frontend-irsa"
    azure.workload.identity/client-id: "<AZURE_MANAGED_IDENTITY_CLIENT_ID>"
```

---

## 5. Hybrid Edge Node Hardening (Ansible)

Install required Ansible Galaxy collections and execute the hardening + validation playbook against your inventory:

```bash
cd ansible
ansible-galaxy collection install ansible.posix community.general

# Dry-run check mode first
ansible-playbook playbooks/harden-edge-nodes.yaml --check --diff

# Apply CIS Level 1 controls and run post-provision assertions
ansible-playbook playbooks/harden-edge-nodes.yaml
```

Refer to [Ansible Hardening Guide](ansible-hardening.md) for the complete control list and required template files.
EOF_GETTING_STARTED
echo "  wrote docs/getting-started.md"

mkdir -p "docs"
cat <<'EOF_ARCHITECTURE' > "docs/architecture.md"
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
EOF_ARCHITECTURE
echo "  wrote docs/architecture.md"

mkdir -p "docs"
cat <<'EOF_TERRAFORM_REFERENCE' > "docs/terraform-reference.md"
# Terraform Infrastructure Reference

All cloud infrastructure is managed declaratively under `infra/terraform/` using **Terraform >= 1.9** with modular separation between reusable provider modules (`modules/`) and environment composition stacks (`envs/`).

---

## Provider Versions & State Architecture

| Setting | Value | Notes |
|---|---|---|
| **Terraform CLI** | `>= 1.9` | Enforced in `infra/terraform/envs/prod/main.tf` |
| **hashicorp/aws** | `~> 5.0` | Primary EKS, VPC, KMS, IRSA, CloudWatch |
| **hashicorp/azurerm** | `~> 4.0` | Secondary AKS, VNet, NSG, Log Analytics, Defender |
| **hashicorp/google** | `~> 6.0` | Data/ML project, GKE Autopilot, BigQuery |
| **hashicorp/tls** | `~> 4.0` | Fetches EKS OIDC root CA thumbprint for IRSA |
| **Remote State Backend** | S3 (`acme-tf-state-prod`, encrypted) | Key: `prod/platform/terraform.tfstate` (`eu-west-1`) |
| **State Locking** | DynamoDB (`acme-tf-locks-prod`) | Prevents concurrent `plan`/`apply` corruption |

### Mandatory Default Tags (AWS Production)

```hcl
tags = {
  Environment = "prod"
  ManagedBy   = "terraform"
  Owner       = "platform-team"
  CostCenter  = "CC-1234"
}
```

---

## Module Catalog

### 1. `modules/aws-network`

Provisions a 3-AZ EKS-ready AWS VPC with private workload subnets, public ALB/NAT subnets (1 NAT Gateway per AZ to eliminate cross-AZ data transfer fees and blast-radius amplification), site-to-site VPN Gateway routing for on-premises CIDRs, and 90-day VPC Flow Logs (CIS AWS 3.9).

| Input Variable | Type | Default | Description |
|---|---|---|---|
| `name` | `string` | *(required)* | Naming prefix for VPC, subnets, NATs, and log groups |
| `cluster_name` | `string` | *(required)* | Applied to `kubernetes.io/cluster/<name> = shared` subnet discovery tags |
| `vpc_cidr` | `string` | `"10.0.0.0/16"` | VPC IPv4 CIDR block (prod uses `10.10.0.0/16`) |
| `az_count` | `number` | `3` | Number of Availability Zones to span |
| `onprem_cidrs` | `list(string)` | `[]` | On-premises CIDRs routed via `aws_vpn_gateway` |
| `tags` | `map(string)` | `{}` | Resource tags merged with component Name/EKS tags |

**Outputs**: `vpc_id`, `private_subnet_ids`, `public_subnet_ids`, `vpn_gateway_id`.

---

### 2. `modules/aws-eks`

Deploys an EKS cluster (`v1.32`) with KMS-encrypted etcd secrets (CIS K8s 2.1), 5 control-plane log streams retained for 90 days, an IAM OIDC provider for IRSA, a tainted `ON_DEMAND` system node group (`m6i.large`, 2–4 nodes), and a diversified `SPOT` workload node group (`m6i.xlarge`, `m6a.xlarge`, `m5.xlarge`, `m5a.xlarge`, 1–50 nodes) using `AL2023_x86_64_STANDARD`.

| Input Variable | Type | Default | Description |
|---|---|---|---|
| `name` | `string` | *(required)* | Cluster prefix (`${var.name}-eks`) |
| `kubernetes_version` | `string` | `"1.32"` | EKS control plane version |
| `vpc_id` | `string` | *(required)* | Target VPC ID |
| `private_subnet_ids` | `list(string)` | *(required)* | Private subnet IDs for control plane ENIs and node groups |
| `kms_key_arn` | `string` | *(required)* | Customer-managed KMS key ARN for etcd secrets encryption |
| `public_api_access` | `bool` | `false` | Disables public API server endpoint in production |
| `tags` | `map(string)` | `{}` | Common resource tags |

> Note: `envs/prod/main.tf` references `module.aws_eks.cluster_oidc_issuer_url` and `module.aws_eks.oidc_provider_arn` when wiring `module.eso_irsa`. Ensure `modules/aws-eks/outputs.tf` exports both values when executing `terraform apply`.

---

### 3. `modules/aws-irsa`

Creates a least-privilege IAM Role bound via OIDC trust conditions (`sub` and `aud = sts.amazonaws.com`) to a single Kubernetes `ServiceAccount` in a specific namespace.

| Input Variable | Type | Default | Description |
|---|---|---|---|
| `cluster_oidc_issuer_url` | `string` | *(required)* | EKS OIDC issuer URL |
| `oidc_provider_arn` | `string` | *(required)* | IAM OIDC provider ARN |
| `name` | `string` | *(required)* | Role name prefix (`${var.name}-irsa`) |
| `namespace` | `string` | *(required)* | Kubernetes namespace allowed to assume role |
| `service_account_name` | `string` | *(required)* | Kubernetes ServiceAccount name |
| `policy_arns` | `list(string)` | `[]` | Managed IAM policy ARNs to attach |
| `inline_policy` | `string` | `""` | Optional JSON inline IAM policy document |
| `tags` | `map(string)` | `{}` | Common resource tags |

**Outputs**: `role_arn`, `role_name`.

---

### 4. `modules/azure-network`

Creates the Azure Virtual Network (`10.20.0.0/16`), `aks-nodes` subnet (`10.20.1.0/24`), `private-endpoints` subnet (`10.20.2.0/24` with network policies disabled for Private Endpoints), an AKS Network Security Group, and an optional Standard Static Public IP for VPN Gateway peering back to AWS Transit Gateway.

| Input Variable | Type | Default | Description |
|---|---|---|---|
| `name` | `string` | *(required)* | Naming prefix (`${var.name}-vnet`) |
| `resource_group` | `string` | *(required)* | Target Azure Resource Group |
| `location` | `string` | `"westeurope"` | Azure region |
| `address_space` | `list(string)` | `["10.20.0.0/16"]` | VNet CIDR space |
| `aws_vpn_peer` | `string` | `""` | AWS Transit Gateway peer IP (allocates VPN GW IP when non-empty) |

**Outputs**: `aks_subnet_id`, `vnet_id`.

---

### 5. `modules/azure-aks`

Deploys a private AKS `v1.32` cluster with Azure AD RBAC, Workload Identity + OIDC issuer, Azure CNI Overlay + Calico NetworkPolicy, `userDefinedRouting` egress, Key Vault CSI secret rotation, Defender for Containers, and a 90-day Log Analytics Workspace. Includes a 3-AZ `system` pool (`Standard_D2s_v5`, 3–6 nodes, ephemeral OS disk) and a `workspot` Spot pool (`Standard_D4s_v5`, 0–50 nodes).

| Input Variable | Type | Default | Description |
|---|---|---|---|
| `name` | `string` | *(required)* | AKS cluster prefix (`${var.name}-aks`) |
| `resource_group` | `string` | *(required)* | Target Resource Group |
| `location` | `string` | `"westeurope"` | Azure region |
| `kubernetes_version` | `string` | `"1.32"` | AKS control plane version |
| `subnet_id` | `string` | *(required)* | VNet subnet ID (`aks-nodes`) |
| `tenant_id` | `string` | *(required)* | Azure AD tenant ID for managed RBAC |
| `private_cluster` | `bool` | `true` | Enables private API server endpoint |

**Outputs**: `cluster_name`, `oidc_issuer_url`, `kube_config_raw` *(sensitive)*.

---

### 6. `modules/gcp-project`

Creates the `platform-data-ml` GCP project, activates required APIs (`compute`, `container`, `bigquery`, `secretmanager`, `aiplatform`), provisions a private-only **GKE Autopilot** cluster (`REGULAR` release channel, master CIDR `172.16.0.0/28`), and creates an EU-resident BigQuery dataset (`platform_analytics`).

| Input Variable | Type | Default | Description |
|---|---|---|---|
| `project_id` | `string` | *(required)* | Globally unique GCP project ID |
| `billing_account` | `string` | *(required, sensitive)* | GCP billing account ID |
| `region` | `string` | `"europe-west1"` | Compute/GKE region |
| `labels` | `map(string)` | `{}` | GCP resource labels |

**Outputs**: `gke_endpoint`, `bq_dataset`.
EOF_TERRAFORM_REFERENCE
echo "  wrote docs/terraform-reference.md"

mkdir -p "docs"
cat <<'EOF_API_REFERENCE' > "docs/api-reference.md"
# Applications, API & Observability Reference

The platform runs two reference microservices engineered to demonstrate cloud-native operability: graceful `SIGTERM` draining, separated Kubernetes probes, structured NDJSON logging with trace correlation, and vendor-neutral OpenTelemetry export.

---

## 1. Frontend Service (`apps/frontend`)

- **Runtime**: Node.js `>= 22` (`node:22-alpine`, unprivileged user `app` UID `1001`)
- **Framework**: Express `4.21.x`, Pino `9.5.x`, OpenTelemetry Node SDK `0.200.x`
- **Instrumentation Bootstrap**: `NODE_OPTIONS="--import /app/src/tracing.js"` ensures OTel patches load before Express or `http` modules initialize.

### HTTP Endpoints

| Path | Method | Response | Behavior |
|---|---|---|---|
| `/` | `GET` | `200 OK` | Returns `{"service":"platform-frontend","version":"<APP_VERSION>"}` |
| `/api/*` | `ALL` | Proxied status / `502` | Strips `/api` prefix, injects OTel propagation headers, forwards to `API_UPSTREAM` with a `3000ms` timeout |
| `/healthz` | `GET` | `200 OK` | Liveness probe — returns `{"status":"ok"}` without checking upstream dependencies |
| `/readyz` | `GET` | `200 OK` / `503` | Readiness probe — flips to `503 {"status":"draining"}` immediately on `SIGTERM`/`SIGINT` |
| `/started` | `GET` | `200 OK` / `504` | Startup probe — returns `200` once `app.listen()` binds to `PORT` |

### Environment Variables

| Variable | Default | Source in K8s | Purpose |
|---|---|---|---|
| `PORT` | `8080` | Container ENV | HTTP listen port |
| `API_UPSTREAM` | `http://platform-backend:8080` | Deployment / Config | Upstream Spring Boot API base URL |
| `SHUTDOWN_GRACE_MS` | `15000` | Container ENV | Drain timeout (must be `<` K8s `terminationGracePeriodSeconds`) |
| `APP_ENV` | `development` | Downward API (`metadata.namespace`) | Environment tag for logs and OTel resource |
| `APP_VERSION` | `0.0.0` | Build / Release ENV | Reported on `/` and structured log base fields |
| `LOG_LEVEL` | `info` | Deployment ENV | Pino log threshold |
| `OTEL_SERVICE_NAME` | `platform-frontend` | Deployment ENV | OpenTelemetry `service.name` attribute |
| `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` | `http://otel-collector:4318/v1/traces` | Deployment ENV | OTLP HTTP trace destination |
| `DB_PASSWORD`, `API_KEY` | *(required in prod)* | ESO `frontend-secrets` | Injected via `envFrom.secretRef` (never stored in Git) |

---

## 2. Backend Service (`apps/backend`)

- **Runtime**: Java `21` (Eclipse Temurin JRE Alpine, layered JAR via `jarmode=layertools`, UID `1001`)
- **JVM Tuning**: `-XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -Djava.security.egd=file:/dev/./urandom`
- **Graceful Shutdown**: `server.shutdown=graceful` with `spring.lifecycle.timeout-per-shutdown-phase=20s`

### REST & Actuator Endpoints

| Path | Method | Query / Body | Response | Notes |
|---|---|---|---|---|
| `/api/v1/products` | `GET` | `?page=0&size=20` | `200 OK` (JSON array) | Sets `app.page` span attribute and returns `X-Trace-Id` response header |
| `/api/v1/products/{id}` | `GET` | Path `id` | `200 OK` / `404 Not Found` | Sample catalog contains `p-1` (Widget) and `p-2` (Gadget) |
| `/api/v1/products` | `POST` | `{name, price, description}` | `201 Created` | Assigns UUID and returns created record |
| `/actuator/health/liveness` | `GET` | — | `200 OK` | Container `HEALTHCHECK` and K8s liveness target |
| `/actuator/health/readiness` | `GET` | — | `200 OK` | K8s readiness target |
| `/actuator/prometheus` | `GET` | — | `200 OK` (OpenMetrics) | Scraped by Prometheus for SLI/SLO evaluation |
| `/actuator/info` | `GET` | — | `200 OK` | Build/service info (`/env` and `/heapdump` explicitly excluded) |

---

## 3. Observability Pipeline (`k8s/observability/otel-collector.yaml`)

All telemetry flows through the central **OpenTelemetry Collector** in the `monitoring` namespace so backend observability tools can be swapped without redeploying application pods:

| Pipeline | Receiver | Processors | Exporter |
|---|---|---|---|
| **Traces** | OTLP gRPC (`:4317`) / HTTP (`:4318`) | `memory_limiter` (400 MiB), `batch` (5s / 1000), `resourcedetection` (env/eks/azure/gcp/system), `tail_sampling` | `otlphttp/tempo` (`http://tempo.monitoring:4318`) |
| **Metrics** | OTLP gRPC / HTTP | `memory_limiter`, `batch`, `resourcedetection` | `prometheus` scrape endpoint (`0.0.0.0:8889`) |
| **Logs** | OTLP gRPC / HTTP | `memory_limiter`, `batch`, `resourcedetection` | `loki` (`http://loki.monitoring:3100/loki/api/v1/push`) |

### Tail-Sampling Policy

1. **Error traces**: `100%` retained (`status_code: [ERROR]`)
2. **High-latency traces**: `100%` retained when duration `> 500ms` (aligned with frontend p99 SLO)
3. **Nominal traffic**: `5%` probabilistic sample to control storage cost

---

## 4. Known Source Items Flagged During Audit

When preparing these services for live cluster deployment, address two code items identified during repository inspection:

1. **`apps/frontend/src/server.js`**: Remove the duplicate `app.get('/started', ...)` handler and remove the trailing `next()` inside `app.use('/api', ...)` so Express waits for the asynchronous `fetch()` proxy call instead of falling through to a 404.
2. **`apps/backend/src/main/resources/application.yaml`**: Consolidate the duplicate `sampler:` key under `otel.traces` into a single valid YAML block, and move `<appender-ref>` inside the matching `<springProfile>` blocks in `logback-spring.xml`.
EOF_API_REFERENCE
echo "  wrote docs/api-reference.md"

mkdir -p "docs"
cat <<'EOF_CI_CD' > "docs/ci-cd.md"
# CI/CD & GitOps Delivery Guide

Delivery is split strictly into **Continuous Integration** (GitHub Actions builds, tests, scans, and signs immutable container digests) and **Continuous Delivery** (Argo CD pulls declarative Kustomize overlays into target clusters and Argo Rollouts gates production traffic).

---

## 1. GitHub Actions Pipelines

Both pipelines run on `ubuntu-24.04` with **path filtering** and **concurrency cancellation** (`cancel-in-progress: true`) so unrelated changes do not burn build minutes and stale PR runs cancel automatically.

| Workflow | Trigger Paths | Build & Test Stage | Coverage / Lint Gate | Promotion Jobs |
|---|---|---|---|---|
| `.github/workflows/frontend-ci.yaml` | `apps/frontend/**`, workflow file | Node 22 (`npm ci`, `npm run lint`, `npm test`) | ESLint + Node test runner | `update-gitops` (dev) |
| `.github/workflows/backend-ci.yaml` | `apps/backend/**`, workflow file | Java 21 Temurin (`./mvnw -B verify -Pcoverage`) | JaCoCo `>= 70%` overall & changed files | `update-gitops` (dev) -> `promote-staging` (environment gate) |

### Required GitHub Permissions & Secrets

- **Permissions**: `id-token: write` (OIDC keyless signing & cloud auth), `contents: read`, `packages: write` (GHCR push), `security-events: write` (Trivy SARIF upload).
- **Secrets**: `GITOPS_PAT` — write-scoped token (or GitHub App machine user in production) used solely to commit updated image tags into `gitops/`. No static AWS/Azure keys are stored in GitHub.
- **Environments**: `staging-promote` (configured with GitHub Environment protection rules for controlled promotion).

---

## 2. Container Supply-Chain Security

Every push to `main` produces a cryptographically verifiable software artifact before any cluster can pull it:

1. **Immutable Tagging**: `docker/metadata-action` tags each build with `sha-<40-char-commit-sha>`, branch name, and semver tags.
2. **BuildKit Registry Cache**: Uses `type=registry,ref=<image>:buildcache,mode=max` for ~80% cache hit rates across ephemeral runners.
3. **SLSA Provenance & SPDX SBOM**: `provenance: true` and `sbom: true` attach attestations directly to the OCI image index.
4. **Vulnerability Gate**: `aquasecurity/trivy-action` scans `<image>@<digest>`, uploads SARIF to the GitHub Security tab (`if: always()`), and **fails the pipeline** (`exit-code: 1`) on any `HIGH` or `CRITICAL` CVE.
5. **Keyless Cosign Signing**: Signs `<image>@<digest>` using the GitHub OIDC token via Sigstore Fulcio and records the signature in the Rekor transparency log.
6. **Admission Enforcement**: `k8s/policies/image-verify.yaml` (Kyverno) verifies the keyless Cosign signature at pod admission time in `platform-prod` and mutates the pod spec to pin `@sha256` digests.

---

## 3. GitOps Promotion & Loop Prevention

After signing succeeds, the `update-gitops` job patches the Kustomize overlay:

```bash
cd gitops/apps/frontend/overlays/dev
kustomize edit set image \
  "ghcr.io/<owner>/platform-frontend=ghcr.io/<owner>/platform-frontend:sha-<commit-sha>"
git commit -m "chore(gitops): frontend dev -> sha-<commit-sha> [skip ci]"
git push
```

Because the commit touches only `gitops/` (outside the `apps/**` path filter) and includes `[skip ci]`, it never triggers an infinite CI loop.

---

## 4. Argo CD Bootstrap & Sync Discipline

- **Root Application** (`gitops/bootstrap/app-of-apps.yaml`): `platform-root` watches `gitops/bootstrap/apps` on `main` with `prune: true`, `selfHeal: true`, `CreateNamespace=true`, and `ServerSideApply=true`.
- **HPA Drift Prevention**: Child Applications (e.g., `frontend-dev.yaml`) configure `ignoreDifferences` on `/spec/replicas` so Argo CD self-heal does not fight HorizontalPodAutoscaler scaling decisions.
- **Notifications**: Root annotations route `on-sync-succeeded` to `#platform-deployments` and `on-health-degraded` to `#platform-incidents`.

---

## 5. Production Canary Rollouts (`Argo Rollouts`)

Production overlays (`gitops/apps/frontend/overlays/prod/rollout.yaml`) use a 6-replica `Rollout` integrated with Gateway API `HTTPRoute` (`frontend-route`) and Prometheus `AnalysisTemplate` (`success-rate`):

| Step | Canary Weight | Pause Duration | Automated Gate (`success-rate`) |
|---|---|---|---|
| **Step 1** | `10%` | `2m` | 5 samples @ 30s: 5xx error ratio `< 1%` AND p99 latency `< 500ms` (abort after 2 failures) |
| **Step 2** | `25%` | `5m` | Same Prometheus SLO verification |
| **Step 3** | `50%` | `5m` | Same Prometheus SLO verification |
| **Step 4** | `100%` | Promote | Canary becomes stable version |

If either metric breaches its threshold twice consecutively, Argo Rollouts automatically aborts the rollout and shifts 100% of traffic back to `frontend-stable`.
EOF_CI_CD
echo "  wrote docs/ci-cd.md"

mkdir -p "docs"
cat <<'EOF_ANSIBLE_HARDENING' > "docs/ansible-hardening.md"
# Ansible Hybrid & Edge Node Hardening

Hybrid on-premises K3s edge nodes (`192.168.100.0/24`) and custom EKS launch templates are hardened with **CIS Benchmark Level 1 for Server** controls using Ansible under `ansible/`.

---

## Execution Settings (`ansible/ansible.cfg`)

| Setting | Value | Rationale |
|---|---|---|
| `inventory` | `inventory/hosts.yaml` | Generated from Terraform outputs post-provision |
| `host_key_checking` | `true` | Enforces pinned `known_hosts` via bastion role; never disabled in prod |
| `forks` | `10` | Balanced parallel execution across edge fleet |
| `timeout` | `30` | Connection timeout in seconds |
| `pipelining` | `true` | Reduces SSH round-trips with `ControlMaster=auto` (`ControlPersist=120s`) |
| `callbacks_enabled` | `profile_tasks, timer` | Surfaces slow tasks during hardening runs |

---

## Playbook Architecture (`playbooks/harden-edge-nodes.yaml`)

Targets host groups `edge, onprem` with `become: true` across three sequential roles:

1. **`os-hardening`**: Applies CIS Level 1 packages, auditd rules, kernel sysctls, module blacklists, password quality, SSH config, fail2ban, and umask. Flushes handlers immediately before verification.
2. **`bastion`**: Configures jump-host access and pins SSH host keys *(referenced role — add under `ansible/roles/bastion/` for your environment)*.
3. **`validate`**: Independently asserts that hardening controls are active on the target host (catches silent failures or configuration drift).

---

## CIS Level 1 Controls Matrix (`roles/os-hardening`)

| CIS Benchmark | Control | Implementation |
|---|---|---|
| **CIS 1.6.2** | Full ASLR enabled | `kernel.randomize_va_space = 2` in `/etc/sysctl.d/99-hardening.conf` |
| **CIS 3.x** | Network stack & filesystem hardening | `rp_filter=1`, `accept_source_route=0`, `log_martians=1`, `tcp_syncookies=1`, `protected_hardlinks=1`, `protected_symlinks=1`, `ip_forward=1` *(required for K8s pod routing)* |
| **CIS 3.5.x** | Disable unused/risky kernel modules | Persistently blacklists `cramfs`, `squashfs`, `udf`, `dccp`, `sctp`, `rds`, `tipc` |
| **CIS 4.1.1 / 4.1.x** | System auditing | Installs `audit`, deploys `/etc/audit/rules.d/hardening.rules` (`0640`), reloads via `augenrules --load` |
| **CIS 5.2.x / 5.2.10** | Hardened SSH daemon | Templates `/etc/ssh/sshd_config.d/hardening.conf` (`0600`) validated with `sshd -T -f %s`, enforces `PermitRootLogin no`, installs `fail2ban` |
| **CIS 5.4.x** | Password complexity (`pwquality`) | `minlen = 14`, `minclass = 4`, `maxrepeat = 3`, `reject_username = 1` |
| **CIS 5.4.5** | Default file creation mask | Sets `umask 027` in `/etc/profile` |

---

## Post-Provision Validation (`roles/validate`)

Running Ansible is insufficient without verifying runtime state. The `validate` role fails the playbook if any of the following assertions fail:

1. `systemd` reports `auditd.ActiveState == "active"`.
2. Effective `sshd -T` output contains `permitrootlogin no`.
3. `ansible.posix.sysctl` check-mode confirms `net.ipv4.conf.all.rp_filter` and `kernel.randomize_va_space` are applied.

> Audit Note: In `ansible/roles/validate/tasks/main.yaml`, the sysctl check loop compares both `rp_filter` and `kernel.randomize_va_space` against `value: "1"`, whereas `os-hardening` sets `kernel.randomize_va_space` to `"2"`. Update the validation task to pass per-item expected values (`rp_filter: "1"`, `randomize_va_space: "2"`) so validation passes cleanly.
EOF_ANSIBLE_HARDENING
echo "  wrote docs/ansible-hardening.md"

mkdir -p "docs"
cat <<'EOF_COMPLIANCE' > "docs/compliance.md"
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
EOF_COMPLIANCE
echo "  wrote docs/compliance.md"

mkdir -p "docs/slo"
cat <<'EOF_SLO_DEFINITIONS' > "docs/slo/slo-definitions.md"
# SLI / SLO Definitions & Error Budget Policy

Service Level Objectives (SLOs) act as the quantitative contract between Product Engineering and SRE. They directly drive **PagerDuty burn-rate alerts**, **Argo Rollouts canary gates** (`k8s/platform/argo-rollouts/analysis-templates.yaml`), and **release-freeze governance**.

---

## 1. Service: `platform-frontend`

| SLI | PromQL / Measurement Definition | 30-Day Rolling SLO | 30-Day Error Budget |
|---|---|---|---|
| **Availability** | `(HTTP 2xx + 3xx) / total requests` | `>= 99.9%` | `43.2 minutes` downtime |
| **Error Ratio** | `HTTP 5xx / total requests` | `<= 0.1%` | `1,000` errors per `1,000,000` requests |
| **Latency (p95)** | `histogram_quantile(0.95, http_server_duration)` | `<= 300ms` | `4.32 hours` violation window |
| **Latency (p99)** | `histogram_quantile(0.99, http_server_duration)` | `<= 500ms` | Aligned with Argo Rollouts `p99-latency` gate |

---

## 2. Service: `platform-backend`

| SLI | Measurement Definition | 30-Day Rolling SLO | 30-Day Error Budget |
|---|---|---|---|
| **Availability** | Spring Actuator `/actuator/health/readiness == UP` | `>= 99.95%` | `21.6 minutes` downtime |
| **API Success Rate** | `(non-5xx) / total requests` on `/api/v1/*` | `>= 99.9%` | `43.2 minutes` equivalent |
| **Latency (p99)** | `/api/v1/*` request duration histogram | `<= 200ms` | Enforced by keeping hot path strictly in-cluster |

---

## 3. Error Budget Burn-Rate Policy

| Burn Rate & Window | Budget Consumed | Operational Action |
|---|---|---|
| `<= 1x` steady | On schedule | Normal feature delivery and progressive rollouts |
| `> 5x` for `1 hour` | `~0.7%` / hr | Page on-call engineer; halt non-critical releases |
| `> 14x` for `5 min` **OR** `> 2x` for `1h` | `~2%` in 1h | **Page immediately** (`severity: page`); freeze all deployments; declare incident |
| `100%` exhausted (30-day window) | `0%` remaining | Feature freeze — engineering shifts exclusively to reliability & tech-debt items until budget recovers |

---

## 4. Prometheus Recording & Alerting Rules

```yaml
groups:
  - name: slo_frontend
    interval: 30s
    rules:
      - record: job:http_requests_total:rate5m
        expr: sum by (job, status_code) (rate(http_server_duration_seconds_count[5m]))

      - record: job:http_success_rate5m
        expr: |
          sum(rate(http_server_duration_seconds_count{http_status_code!~"5.."}[5m]))
          /
          sum(rate(http_server_duration_seconds_count[5m]))

      - alert: FrontendHighErrorBudgetBurn
        expr: |
          (
            job:http_success_rate5m < bool 0.999
            and
            job:http_success_rate5m < bool 0.999 offset 1h
          ) * 14 > 1
        for: 2m
        labels:
          severity: page
          team: platform
        annotations:
          summary: "Frontend error budget burning at >= 14x for > 2 min"
          runbook: "docs/runbooks/frontend-high-error-rate.md"
```

---

## 5. Alignment with Argo Rollouts Canary Analysis

During production deployments, `k8s/platform/argo-rollouts/analysis-templates.yaml` evaluates two live Prometheus metrics over 5 samples at 30-second intervals (`2.5 min` per canary step):

- **`error-ratio`**: Fails if 5xx ratio `>= 1%` for 2 consecutive samples (`failureLimit: 2`).
- **`p99-latency`**: Fails if p99 latency `>= 500ms` for 2 consecutive samples (`failureLimit: 2`).
EOF_SLO_DEFINITIONS
echo "  wrote docs/slo/slo-definitions.md"

mkdir -p "docs/dr"
cat <<'EOF_DISASTER_RECOVERY' > "docs/dr/disaster-recovery-plan.md"
# Disaster Recovery & Business Continuity Plan

This plan defines Recovery Time Objectives (RTO), Recovery Point Objectives (RPO), failover mechanics from **AWS `eu-west-1`** to **Azure `westeurope`**, backup retention policies, and mandatory quarterly game-day validation.

---

## 1. Recovery Objectives (RTO / RPO)

| Tier | Component | Target RTO | Target RPO | Recovery Strategy |
|---|---|---|---|---|
| **Tier 0** | `platform-frontend` | `< 15 min` | `0` (stateless) | Warm AKS peer + Argo CD auto-sync + Route 53 health-check failover |
| **Tier 0** | `platform-backend` | `< 15 min` | `0` (stateless) | Warm AKS peer + Argo CD auto-sync + Route 53 health-check failover |
| **Tier 1** | Config Database (PostgreSQL) | `< 1 hour` | `< 5 min` | RDS Multi-AZ + cross-cloud logical replication (Debezium -> Azure SQL) |
| **Tier 1** | Terraform State (S3) | `< 30 min` | `< 15 min` | S3 versioning + Cross-Region Replication (CRR) |
| **Tier 2** | Argo CD Control Plane | `< 2 hours` | `< 1 hour` | Daily Velero backup to S3 + declarative Git repo rebuild |

---

## 2. Failure Scenarios & Failover Procedures

### Scenario A: EKS Node Group Failure (All 3 AZs)

- **Detection**: Prometheus `KubeNodeNotReady` alert fires within `2 min`.
- **Failover Steps**:
  1. Promote the Azure AKS warm DR peer by updating the target cluster in Argo CD / GitOps manifests and committing to `main`.
  2. Verify AKS `workspot` Spot pool scales up from `0` and pods pass `/readyz` + `/actuator/health/readiness`.
  3. Switch Route 53 record for `api.acme.com` to the Azure AKS Ingress IP (or allow automated Route 53 health-check failover).
- **Expected RTO**: `< 5 min` (automated DNS health checks) / `10–15 min` (manual cutover).

### Scenario B: Full AWS `eu-west-1` Region Outage

- **Failover Target**: Azure AKS in `westeurope` (`10.20.0.0/16`).
- **Database Promotion**: Promote the Azure PostgreSQL/SQL read replica fed by Debezium logical replication and verify write consistency.
- **Secrets Continuity**: AKS workloads authenticate via Azure Workload Identity against `ClusterSecretStore/azure-keyvault`.
- **DNS Cutover**: Route 53 latency-based routing with health checks fails over in `< 60 seconds`.
- **Communications**: PagerDuty triggers Slack `#platform-incidents` within `2 min`.

### Scenario C: Argo CD Control Plane Unavailable

- **Blast Radius**: Running workloads remain completely unaffected; only new GitOps syncs are paused.
- **Recovery**:
  ```bash
  velero restore create --from-backup argocd-daily
  kubectl -n argocd rollout status deploy/argocd-server
  ```
- **Expected RTO**: `< 30 min`.

### Scenario D: AWS Secrets Manager Unavailable

- **Blast Radius**: Existing running pods continue serving; ESO cannot refresh secrets until API recovers.
- **Built-in Mitigation**: `ExternalSecret` resources set `deletionPolicy: Retain`, keeping existing Kubernetes Secrets intact so newly scheduled pods can still start using cached secret values. ESO automatically retries with exponential backoff.

---

## 3. Backup & Retention Schedule

| Asset | Backup Mechanism | Destination | Frequency | Retention |
|---|---|---|---|---|
| **Cluster Objects (All NS)** | Velero | S3 `acme-dr-backups/velero/` | Daily | `30 days` |
| **PostgreSQL Database** | RDS Automated + Snapshots | Encrypted S3 | Continuous / 1h | `35 days` |
| **Terraform State** | S3 Object Versioning + CRR | Versioned S3 bucket | Every `apply` | `90 days` |
| **Argo CD / GitOps Specs** | Declarative Git | GitHub (replicated) | Continuous | Indefinite |

---

## 4. Quarterly Chaos & Failover Validation

Failover assumptions rot if untested. Run the Chaos Mesh node-failure experiment quarterly (store under `chaos/node-kill.yaml`) and record findings in a post-drill report:

```yaml
apiVersion: chaos-mesh.org/v1alpha1
kind: NodeChaos
metadata:
  name: kill-workload-node
spec:
  action: node-failure
  mode: random-max-percent
  value: "33"
  selector:
    nodeSelectors:
      role: workload
  duration: 10m
  scheduler:
    cron: "@monthly"
```
EOF_DISASTER_RECOVERY
echo "  wrote docs/dr/disaster-recovery-plan.md"

mkdir -p "docs/runbooks"
cat <<'EOF_RUNBOOK_FRONTEND' > "docs/runbooks/frontend-high-error-rate.md"
# Runbook: Frontend High Error Rate (5xx)

- **Triggering Alert**: `FrontendHighErrorBudgetBurn` (`severity: page`, `team: platform`)
- **Customer Impact**: Elevated HTTP 5xx responses; 30-day error budget burning at `>= 14x`
- **Target Triage Time**: Mitigate or roll back within `10 minutes`

---

## Step 0 — Acknowledge & Assess Scope (0–2 min)

1. Acknowledge the PagerDuty incident to halt escalation timers.
2. Post an initial status message in `#platform-incidents`.
3. Determine blast radius (single pod, single AZ, or cluster-wide):

```bash
kubectl -n platform-prod get pods -l app.kubernetes.io/name=frontend -o wide
kubectl -n platform-prod top pods -l app.kubernetes.io/name=frontend
```

---

## Step 1 — Check Recent Deployments & Canary Rollouts (Most Common Cause)

Inspect Argo CD sync history and active Argo Rollouts canary progression:

```bash
argocd app history frontend-prod
kubectl argo rollouts list rollouts -n platform-prod
kubectl argo rollouts status frontend -n platform-prod
```

If a canary rollout is in progress and has not yet auto-aborted:

```bash
# Immediately halt canary and shift 100% traffic back to stable
kubectl argo rollouts abort frontend -n platform-prod

# Roll back to previous stable revision
kubectl argo rollouts undo frontend -n platform-prod
```

> Critical GitOps Step: Immediately revert the offending image tag commit in `gitops/apps/frontend/overlays/prod/kustomization.yaml`. Otherwise Argo CD `selfHeal: true` will re-apply the broken image on the next 3-minute reconciliation cycle.

---

## Step 2 — Isolate Upstream vs. Frontend Failures (502 Diagnosis)

Check Grafana's **Backend Dashboard** (error ratio + p99 latency) and trace a failing request using its `X-Trace-Id` header in **Tempo**:

- **Backend degraded**: Pivot to backend triage and inspect database / downstream dependencies.
- **Backend healthy, frontend returning `502 upstream_unavailable`**: Verify in-cluster DNS, NetworkPolicies, and ClusterIP reachability from a frontend pod:

```bash
kubectl -n platform-prod exec deploy/frontend -- \
  wget -qO- http://platform-backend:8080/actuator/health/readiness
```

---

## Step 3 — Check Resource Exhaustion & Spot Interruptions

```bash
kubectl -n platform-prod describe hpa frontend
kubectl -n platform-prod get events --field-selector involvedObject.kind=Pod --sort-by='.lastTimestamp' | tail -30
```

- **HPA pinned at `maxReplicas` (20)**: Inspect Karpenter provisioning logs and AWS EC2 Spot interruption events.
- **Pods restarting with `OOMKilled` (exit code `137`)**: Compare actual memory usage against the `256Mi` memory limit in `gitops/apps/frontend/base/deployment.yaml` and raise via PR (note: CPU limits are intentionally unset to avoid throttling p99 latency).

---

## Step 4 — Escalation & Communications

| Role | Trigger | Channel |
|---|---|---|
| **Primary On-Call** | Immediate on alert | PagerDuty + `#platform-incidents` |
| **Secondary / Team Lead** | Unresolved after `15 min` | PagerDuty escalation |
| **External Status Page** | User-facing impact `> 10 min` | Notify Comms Lead (owns status template) |

---

## Step 5 — Post-Incident Follow-Up (Within 48 Hours)

Publish a blameless post-incident report covering:
1. Exact timeline (detection, mitigation, full recovery)
2. Root cause & contributing factors
3. Total 30-day error budget consumed
4. Concrete follow-up actions with owners (e.g., adding endpoint-specific latency checks to `AnalysisTemplate`).
EOF_RUNBOOK_FRONTEND
echo "  wrote docs/runbooks/frontend-high-error-rate.md"

cat <<'EOF_CONTRIBUTING' > "CONTRIBUTING.md"
# Contributing to Multi-Cloud Platform

Thank you for contributing to `mjpinot/multicloud-platform`. This repository models strict production platform engineering standards — every change flows through Git review, automated validation, and declarative reconciliation.

---

## 1. Golden Rules

1. **No Manual Cluster Mutations**: Never apply ad-hoc `kubectl edit` or `kubectl patch` changes to live environments. All cluster changes must be committed under `gitops/` or `k8s/`.
2. **Zero Plaintext Secrets**: Never commit API keys, cloud credentials, kubeconfigs, or passwords. Use External Secrets Operator (`ExternalSecret`) backed by AWS Secrets Manager or Azure Key Vault.
3. **Architecture Decisions Require an ADR**: Any structural change (new cloud provider, mesh, ingress controller, autoscaler, or secret engine) must be proposed via a new ADR under `docs/adr/NNN-short-title.md` before modifying Terraform modules.

---

## 2. Local Validation Before Opening a PR

### Frontend Changes (`apps/frontend/**`)

```bash
cd apps/frontend
npm ci
npm run lint
npm test
```

### Backend Changes (`apps/backend/**`)

```bash
cd apps/backend
./mvnw -B verify -Pcoverage   # Enforces >= 70% JaCoCo coverage
```

### Terraform Changes (`infra/terraform/**`)

```bash
cd infra/terraform/envs/prod
terraform fmt -check -recursive ../../
terraform init -backend=false
terraform validate
```

### Kubernetes & GitOps Changes (`gitops/**`, `k8s/**`)

```bash
kustomize build gitops/apps/frontend/overlays/dev > /dev/null
kustomize build gitops/apps/frontend/overlays/prod > /dev/null
```

---

## 3. Commit & PR Conventions

Use Conventional Commits so release notes and GitOps automation remain legible:

- `feat(infra): add AWS Transit Gateway peering module`
- `fix(frontend): remove duplicate /started probe handler`
- `docs(adr): add ADR-006 service mesh evaluation`
- `chore(gitops): frontend dev -> sha-<commit> [skip ci]` *(reserved for CI automation)*

---

## 4. Pull Request Checklist

- [ ] Changes are scoped cleanly (avoid mixing app code, Terraform, and GitOps refactors in one PR)
- [ ] Security controls preserved (non-root UID `1001`, `readOnlyRootFilesystem: true`, least-privilege IAM)
- [ ] Observability preserved (structured JSON logging + OpenTelemetry trace propagation)
- [ ] Documentation updated (`README.md`, `docs/terraform-reference.md`, or ADR as applicable)
EOF_CONTRIBUTING
echo "  wrote CONTRIBUTING.md"

mkdir -p "docs/adr"
cat <<'EOF_ADR_001' > "docs/adr/001-multi-cloud-strategy.md"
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
EOF_ADR_001
echo "  wrote docs/adr/001-multi-cloud-strategy.md"

mkdir -p "docs/adr"
cat <<'EOF_ADR_002' > "docs/adr/002-gitops-tooling.md"
# ADR-002: Kustomize vs. Helm for Deployment Manifests

- **Status**: Accepted
- **Scope**: All Kubernetes manifests under `gitops/` and `k8s/`

---

## Context

Argo CD requires a deterministic way to render Kubernetes manifests across `dev`, `staging`, and `prod`. Candidates: Kustomize, Helm, or raw duplicated YAML per environment.

## Decision

- **Kustomize** for all **first-party application manifests** (`platform-frontend`, `platform-backend`).
- **Helm** exclusively for consuming **third-party charts** (`kube-prometheus-stack`, `external-secrets`, `kyverno`, `argo-rollouts`).

## Rationale

- **Diffs Over Templates**: Kustomize overlays (`overlays/dev`, `overlays/prod`) express environment differences as declarative patches. Pull request reviewers see exact YAML diffs rather than debugging nested Go templates and `values.yaml` precedence chains.
- **Zero Extra DSL**: Native to `kubectl` and Argo CD; CI promotion uses idempotent `kustomize edit set image`.
- **Pragmatic Ecosystem Reuse**: Upstream operators ship and maintain Helm charts; re-implementing them in Kustomize creates unnecessary maintenance burden.

## Trade-Offs

- Kustomize lacks native release rollback commands — Argo CD + Git revert provides auditable rollbacks instead.
- Cross-application ordering relies on Argo CD sync waves rather than Helm chart sub-dependencies.
- If future multi-tenant cluster count grows dynamically, Argo CD `ApplicationSet` + Helm may supersede this ADR.
EOF_ADR_002
echo "  wrote docs/adr/002-gitops-tooling.md"

mkdir -p "docs/adr"
cat <<'EOF_ADR_003' > "docs/adr/003-app-of-apps.md"
# ADR-003: Argo CD Sync Policy — App-of-Apps & Auto-Sync by Environment

- **Status**: Accepted
- **References**: `gitops/bootstrap/app-of-apps.yaml`, `gitops/bootstrap/apps/frontend-dev.yaml`

---

## Context

We need both a cluster bootstrap pattern (App-of-Apps vs. ApplicationSet) and a sync policy (`automated` vs. manual) across `dev`, `staging`, and `prod`.

## Decision

- **Bootstrap Pattern**: App-of-Apps — a single `platform-root` Application reconciles child Application specs in `gitops/bootstrap/apps/`.
- **Sync Policy**: `automated: { prune: true, selfHeal: true }` across `dev`, `staging`, and `prod`.
- **Production Guardrails**: Enforce Argo CD **sync windows** (09:00–16:00 UTC Mon–Fri, overrideable via `argocd app sync --force` during emergencies) and gate actual pod traffic via **Argo Rollouts** canary analysis.

## Rationale

- **Eliminate Drift**: Manual sync invites ad-hoc `kubectl patch` hotfixes that diverge from Git. `selfHeal: true` reverts out-of-band mutations within Argo CD's reconciliation loop.
- **Separate Manifest Sync from Traffic Cutover**: Auto-sync delivers desired state promptly, while Argo Rollouts safely shifts traffic `10% -> 25% -> 50% -> 100%` with automated Prometheus rollback.
- **Explicit Environment Review**: Because environments are fixed (`dev/staging/prod`), adding a new environment is a plain YAML file in `gitops/bootstrap/apps/` reviewed in a PR.

## Trade-Offs

- **HPA Conflict**: Argo CD treats HPA replica changes as drift unless ignored; mitigated via `ignoreDifferences` on `/spec/replicas`.
- **Bootstrap Chicken-and-Egg**: Requires one initial `kubectl apply -f gitops/bootstrap/app-of-apps.yaml` at cluster creation.
EOF_ADR_003
echo "  wrote docs/adr/003-app-of-apps.md"

mkdir -p "docs/adr"
cat <<'EOF_ADR_004' > "docs/adr/004-sync-vs-async.md"
# ADR-004: Synchronous REST vs. Event-Driven Communication

- **Status**: Accepted
- **References**: `apps/frontend/src/server.js`, `apps/backend/`

---

## Context

The frontend calls the backend via REST inside EKS. As the backend integrates with the GCP ML tier and the on-premises ERP system across VPN links, we must decide where to keep synchronous HTTP versus introducing asynchronous message brokers.

## Decision

- **Frontend -> Backend (In-Cluster)**: Synchronous REST over ClusterIP / Gateway API.
- **Backend -> GCP ML Tier**: Asynchronous event streaming (Amazon MSK mirrored to GCP Pub/Sub).
- **Backend -> On-Premises ERP**: Asynchronous queue with Dead-Letter Queue (DLQ) and idempotent consumers.

## Rationale

- **Protect SLOs from Cross-Cloud Latency**: Cross-cloud RTT (`eu-west-1` to BigQuery) is 30–80ms. Fanning out three synchronous calls would consume the entire `200ms` backend p99 latency budget.
- **Decouple Maintenance Windows**: The legacy on-premises ERP has monthly maintenance windows. Async queuing buffers writes gracefully without cascading timeouts or retry storms.
- **Keep User Read-After-Write Simple**: Adding a broker between frontend and backend adds 10–20ms latency and distributed failure complexity with no resilience benefit.

## Trade-Offs

- Requires operating dual paradigms (REST + MSK/Pub/Sub) and Avro schema governance.
- Distributed tracing becomes mandatory across async boundaries — satisfied by OpenTelemetry instrumentation from day one.
EOF_ADR_004
echo "  wrote docs/adr/004-sync-vs-async.md"

mkdir -p "docs/adr"
cat <<'EOF_ADR_005' > "docs/adr/005-autoscaling.md"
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
EOF_ADR_005
echo "  wrote docs/adr/005-autoscaling.md"

echo "Done. Review changes with: git status && git diff"