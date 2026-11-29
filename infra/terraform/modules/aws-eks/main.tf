# AWS EKS Cluster with Managed Node Groups: system (on-demand) + workload (spot).
# Why split node groups:
#  - System nodes run kube-system controllers, CSI drivers, Argo CD — these cannot
#    tolerate 2-min spot interruption warnings; on-demand prevents that risk.
#  - Application workload nodes use Spot for 60-70% cost reduction. Pods are designed
#    for graceful shutdown (terminationGracePeriodSeconds + PDB), so interruption is
#    handled cleanly. KEDA + HPA ensures we have enough replicas that a spot interruption
#    of one node doesn't breach our SLO.
# Pattern: Karpenter supersedes the built-in Cluster Autoscaler for optimal bin-packing.

terraform {
  required_providers {
    aws  = { source = "hashicorp/aws",  version = "~> 5.0" }
    tls  = { source = "hashicorp/tls",  version = "~> 4.0" }
  }
}

locals {
  cluster_name = "${var.name}-eks"
}

# --- EKS Control Plane -------------------------------------------------------
resource "aws_eks_cluster" "this" {
  name     = local.cluster_name
  version  = var.kubernetes_version
  role_arn = aws_iam_role.cluster.arn

  vpc_config {
    subnet_ids              = var.private_subnet_ids
    endpoint_private_access = true
    endpoint_public_access  = var.public_api_access  # false in prod (bastion + private link)
    security_group_ids      = [aws_security_group.cluster.id]
  }

  encryption_config {
    resources = ["secrets"]
    provider {
      key_arn = var.kms_key_arn   # encrypt etcd secrets at rest (CIS EKS 2.1)
    }
  }

  # Audit logs to CloudWatch for SIEM; they give a perfect trail of all API calls
  enabled_cluster_log_types = ["api", "audit", "authenticator", "controllerManager", "scheduler"]

  tags = var.tags

  depends_on = [
    aws_iam_role_policy_attachment.cluster_policy,
    aws_cloudwatch_log_group.eks,
  ]
}

resource "aws_cloudwatch_log_group" "eks" {
  name              = "/aws/eks/${local.cluster_name}/cluster"
  retention_in_days = 90
  tags              = var.tags
}

# --- OIDC provider for IRSA ---------------------------------------------------
# IRSA (IAM Roles for Service Accounts) lets pods assume IAM roles without any
# static credentials by exchanging a Kubernetes-signed JWT for temporary AWS creds.
resource "aws_iam_openid_connect_provider" "this" {
  url            = aws_eks_cluster.this.identity[0].oidc[0].issuer
  client_id_list = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.oidc.certificates[0].sha1_fingerprint]
}

data "tls_certificate" "oidc" {
  url = aws_eks_cluster.this.identity[0].oidc[0].issuer
}

# --- System node group (on-demand) -------------------------------------------
resource "aws_eks_node_group" "system" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "system"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = var.private_subnet_ids
  ami_type        = "AL2023_x86_64_STANDARD"
  capacity_type   = "ON_DEMAND"

  instance_types = ["m6i.large"]   # 2vCPU/8GB — cheap enough for system pods

  scaling_config {
    desired_size = 2
    min_size     = 2
    max_size     = 4
  }

  # Taint: prevent workload pods from landing here unless they explicitly tolerate it
  taint {
    key    = "CriticalAddonsOnly"
    value  = "true"
    effect = "NO_SCHEDULE"
  }

  update_config {
    max_unavailable_percentage = 33   # rolling update of nodes
  }

  labels = { role = "system" }
  tags   = var.tags

  depends_on = [aws_iam_role_policy_attachment.node_policies]
  lifecycle { ignore_changes = [scaling_config[0].desired_size] }  # Cluster Autoscaler owns this
}

# --- Workload Spot node group -------------------------------------------------
resource "aws_eks_node_group" "workload_spot" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "workload-spot"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = var.private_subnet_ids
  ami_type        = "AL2023_x86_64_STANDARD"
  capacity_type   = "SPOT"

  # Multiple instance types: Spot is a capacity market. Specifying multiple types
  # gives the placement algorithm more options → lower interruption probability.
  instance_types = ["m6i.xlarge", "m6a.xlarge", "m5.xlarge", "m5a.xlarge"]

  scaling_config {
    desired_size = 3
    min_size     = 1
    max_size     = 50
  }

  update_config { max_unavailable_percentage = 33 }

  labels = { role = "workload", "kubernetes.io/spot" = "true" }
  tags   = var.tags

  depends_on = [aws_iam_role_policy_attachment.node_policies]
  lifecycle { ignore_changes = [scaling_config[0].desired_size] }
}

# --- IAM: Cluster role --------------------------------------------------------
resource "aws_iam_role" "cluster" {
  name               = "${local.cluster_name}-role"
  assume_role_policy = data.aws_iam_policy_document.cluster_assume.json
  tags               = var.tags
}

data "aws_iam_policy_document" "cluster_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy_attachment" "cluster_policy" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

# --- IAM: Node role (least-privilege) ----------------------------------------
resource "aws_iam_role" "node" {
  name               = "${local.cluster_name}-node-role"
  assume_role_policy = data.aws_iam_policy_document.node_assume.json
  tags               = var.tags
}

data "aws_iam_policy_document" "node_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy_attachment" "node_policies" {
  for_each = toset([
    "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy",
    "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly",
    "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy",
  ])
  role       = aws_iam_role.node.name
  policy_arn = each.value
}

resource "aws_security_group" "cluster" {
  name        = "${local.cluster_name}-cluster-sg"
  description = "EKS cluster control plane SG"
  vpc_id      = var.vpc_id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = var.tags
}
