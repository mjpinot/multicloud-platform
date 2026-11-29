# IRSA module: creates an IAM Role bound to a specific Kubernetes ServiceAccount.
# Pattern: each workload gets its own role with the minimum set of permissions needed.
# The trust policy uses the OIDC issuer + subject condition so ONLY pods running
# as that specific ServiceAccount in that specific namespace can assume the role —
# even a compromised pod in another namespace cannot steal credentials.
variable "cluster_oidc_issuer_url" { type = string }
variable "oidc_provider_arn"       { type = string }
variable "name"                    { type = string }
variable "namespace"               { type = string }
variable "service_account_name"    { type = string }
variable "policy_arns"             { type = list(string); default = [] }
variable "inline_policy"           { type = string; default = "" }
variable "tags"                    { type = map(string); default = {} }

locals {
  oidc_host = replace(var.cluster_oidc_issuer_url, "https://", "")
}

data "aws_iam_policy_document" "assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["system:serviceaccount:${var.namespace}:${var.service_account_name}"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name               = "${var.name}-irsa"
  assume_role_policy = data.aws_iam_policy_document.assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "managed" {
  for_each   = toset(var.policy_arns)
  role       = aws_iam_role.this.name
  policy_arn = each.value
}

resource "aws_iam_role_policy" "inline" {
  count  = var.inline_policy != "" ? 1 : 0
  name   = "inline"
  role   = aws_iam_role.this.id
  policy = var.inline_policy
}

output "role_arn"  { value = aws_iam_role.this.arn }
output "role_name" { value = aws_iam_role.this.name }
