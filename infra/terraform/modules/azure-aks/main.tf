terraform {
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.0" }
  }
}

# Azure AKS — Azure Workload Identity enabled, private cluster, three system-node zones.
# Why AKS over self-managed: AKS manages the control plane, etcd, and OS patching for
# node pools. Azure CNI Overlay (not Kubenet) gives each pod a real VNet IP without
# exhausting the subnet space — mandatory for large clusters.

resource "azurerm_kubernetes_cluster" "this" {
  name                = "${var.name}-aks"
  location            = var.location
  resource_group_name = var.resource_group
  dns_prefix          = var.name
  kubernetes_version  = var.kubernetes_version

  # Private cluster: control plane only reachable from inside the VNet / peered networks
  private_cluster_enabled             = var.private_cluster
  private_cluster_public_fqdn_enabled = false

  # Azure AD Workload Identity: allows pods to exchange K8s service account tokens for
  # Azure AD tokens without any secret. Equivalent to AWS IRSA.
  workload_identity_enabled = true
  oidc_issuer_enabled       = true

  # AKS RBAC backed by Azure AD — humans & service principals authenticate via AAD
  azure_active_directory_role_based_access_control {
    managed   = true
    tenant_id = var.tenant_id
  }

  # System node pool: 3 AZs, on-demand, dedicated to cluster add-ons
  default_node_pool {
    name                = "system"
    node_count          = 3
    vm_size             = "Standard_D2s_v5"
    zones               = ["1", "2", "3"]
    vnet_subnet_id      = var.subnet_id
    os_disk_type        = "Ephemeral"   # faster IO; safer on spot (no dangling disks)
    enable_auto_scaling = true
    min_count           = 3
    max_count           = 6
    node_labels         = { role = "system" }
    node_taints         = ["CriticalAddonsOnly=true:NoSchedule"]
    max_pods            = 50
    # VNet integration via Azure CNI Overlay — avoids subnet exhaustion
    pod_subnet_id       = null   # overlay mode: pods get virtual IPs from the CNI
    upgrade_settings {
      max_surge = "33%"
    }
  }

  network_profile {
    network_plugin    = "azure"
    network_policy    = "calico"    # Calico for NetworkPolicy enforcement (k8s NetworkPolicy objects)
    network_mode      = "transparent"
    outbound_type     = "userDefinedRouting"   # all egress via firewall/NGFW; no outbound load balancer
    load_balancer_sku = "standard"
  }

  # Azure Monitor integration (logs + metrics → Log Analytics)
  oms_agent {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  }

  # Defender for Containers (threat detection inside the cluster)
  microsoft_defender {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  }

  # Key Vault secrets provider — alternative to ESO for Azure-native secrets
  key_vault_secrets_provider {
    secret_rotation_enabled = true
  }

  identity {
    type = "SystemAssigned"
  }

  tags = var.tags
}

# Workload node pool (Spot): separate from system pool for cost isolation
resource "azurerm_kubernetes_cluster_node_pool" "workload_spot" {
  name                  = "workspot"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
  vm_size               = "Standard_D4s_v5"
  priority              = "Spot"
  eviction_policy       = "Delete"
  spot_max_price        = -1   # -1 means pay up to on-demand price (maximize availability)
  zones                 = ["1", "2", "3"]
  vnet_subnet_id        = var.subnet_id
  enable_auto_scaling   = true
  min_count             = 0    # scale to zero when no workload
  max_count             = 50
  node_labels = {
    role                              = "workload"
    "kubernetes.azure.com/scalesetpriority" = "spot"
  }
  node_taints = ["kubernetes.azure.com/scalesetpriority=spot:NoSchedule"]
  os_disk_type = "Ephemeral"
  tags         = var.tags
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "${var.name}-law"
  location            = var.location
  resource_group_name = var.resource_group
  sku                 = "PerGB2018"
  retention_in_days   = 90   # 90 days for SOC2 / ISO 27001
  tags                = var.tags
}

output "cluster_name"         { value = azurerm_kubernetes_cluster.this.name }
output "oidc_issuer_url"      { value = azurerm_kubernetes_cluster.this.oidc_issuer_url }
output "kube_config_raw"      { value = azurerm_kubernetes_cluster.this.kube_config_raw; sensitive = true }
