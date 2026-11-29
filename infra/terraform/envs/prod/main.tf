# Production environment stack.
# This calls the shared modules with production-grade settings.
# Remote state is stored in S3 (AWS) + Azure Storage (Azure) with DynamoDB locking.
# Why separate state per environment: a plan in dev must NEVER touch prod state.
# Why per-cloud separate state: Azure resources are managed by azurerm, AWS by aws;
# separate states allow running providers in parallel without lock contention.

terraform {
  required_version = ">= 1.9"
  required_providers {
    aws    = { source = "hashicorp/aws",    version = "~> 5.0" }
    azurerm= { source = "hashicorp/azurerm",version = "~> 4.0" }
    google = { source = "hashicorp/google", version = "~> 6.0" }
  }
  backend "s3" {
    # Templated by the CI init command:
    # terraform init -backend-config=backends/prod-aws.tfbackend
    bucket         = "acme-tf-state-prod"
    key            = "prod/platform/terraform.tfstate"
    region         = "eu-west-1"
    encrypt        = true
    dynamodb_table = "acme-tf-locks-prod"   # prevents concurrent plan/apply races
  }
}

provider "aws" {
  region = "eu-west-1"
  default_tags { tags = local.tags }
}

provider "azurerm" {
  features {}
  subscription_id = var.azure_subscription_id
}

locals {
  env  = "prod"
  name = "platform-${local.env}"
  tags = {
    Environment = local.env
    ManagedBy   = "terraform"
    Owner       = "platform-team"
    CostCenter  = "CC-1234"
  }
}

# AWS VPC
module "aws_network" {
  source       = "../../modules/aws-network"
  name         = local.name
  cluster_name = "${local.name}-eks"
  vpc_cidr     = "10.10.0.0/16"
  az_count     = 3
  onprem_cidrs = ["192.168.100.0/24"]   # on-premises datacenter CIDR
  tags         = local.tags
}

# KMS key for EKS secrets encryption (CIS EKS 2.1)
resource "aws_kms_key" "eks" {
  description             = "EKS secrets encryption - ${local.name}"
  deletion_window_in_days = 30
  enable_key_rotation     = true
  tags                    = local.tags
}

# EKS cluster
module "aws_eks" {
  source             = "../../modules/aws-eks"
  name               = local.name
  vpc_id             = module.aws_network.vpc_id
  private_subnet_ids = module.aws_network.private_subnet_ids
  kms_key_arn        = aws_kms_key.eks.arn
  public_api_access  = false   # prod: API server only via private link / bastion
  tags               = local.tags
}

# IRSA role for the ESO (External Secrets Operator) to read from Secrets Manager
module "eso_irsa" {
  source                  = "../../modules/aws-irsa"
  name                    = "eso"
  cluster_oidc_issuer_url = module.aws_eks.cluster_oidc_issuer_url
  oidc_provider_arn       = module.aws_eks.oidc_provider_arn
  namespace               = "external-secrets"
  service_account_name    = "external-secrets-sa"
  inline_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
      Resource = "arn:aws:secretsmanager:eu-west-1:*:secret:platform/*"
    }]
  })
  tags = local.tags
}

# Azure AKS (EU DR / sovereignty tier)
module "azure_aks" {
  source          = "../../modules/azure-aks"
  name            = local.name
  resource_group  = var.azure_resource_group
  location        = "westeurope"
  subnet_id       = var.azure_subnet_id
  tenant_id       = var.azure_tenant_id
  private_cluster = true
  tags            = local.tags
}

variable "azure_subscription_id" {}
variable "azure_resource_group"  {}
variable "azure_subnet_id"       {}
variable "azure_tenant_id"       {}
