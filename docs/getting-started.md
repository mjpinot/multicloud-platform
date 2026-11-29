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
