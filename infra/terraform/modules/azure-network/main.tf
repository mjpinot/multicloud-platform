terraform {
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.0" }
  }
}

variable "name"           { type = string }
variable "resource_group" { type = string }
variable "location"       { type = string; default = "westeurope" }
variable "address_space"  { type = list(string); default = ["10.20.0.0/16"] }
variable "aws_vpn_peer"   { type = string; default = "" }   # AWS Transit Gateway VPN IP
variable "tags"           { type = map(string); default = {} }

resource "azurerm_virtual_network" "this" {
  name                = "${var.name}-vnet"
  resource_group_name = var.resource_group
  location            = var.location
  address_space       = var.address_space
  tags                = var.tags
}

resource "azurerm_subnet" "aks_nodes" {
  name                 = "aks-nodes"
  resource_group_name  = var.resource_group
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.20.1.0/24"]
}

resource "azurerm_subnet" "private_endpoints" {
  name                 = "private-endpoints"
  resource_group_name  = var.resource_group
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.20.2.0/24"]
  # Disable network policies so Private Endpoints can be attached
  private_endpoint_network_policies = "Disabled"
}

# Azure Network Watcher flow logs (equivalent to VPC Flow Logs on AWS)
resource "azurerm_network_security_group" "aks" {
  name                = "${var.name}-aks-nsg"
  resource_group_name = var.resource_group
  location            = var.location
  tags                = var.tags
}

# VPN Gateway for connectivity back to AWS Transit Gateway / on-prem
resource "azurerm_public_ip" "vpn_gw" {
  count               = var.aws_vpn_peer != "" ? 1 : 0
  name                = "${var.name}-vpn-gw-ip"
  resource_group_name = var.resource_group
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

output "aks_subnet_id"    { value = azurerm_subnet.aks_nodes.id }
output "vnet_id"          { value = azurerm_virtual_network.this.id }
