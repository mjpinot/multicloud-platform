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
