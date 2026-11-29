# AWS VPC — EKS-ready, multi-AZ, private subnets for workloads.
# Why private subnets for workloads: nodes are not reachable from the internet;
# only the NAT Gateway and the ALB (via public subnets) face the internet.
# This is a hard compliance requirement for most SOC2/PCI workloads.

locals {
  az_count = min(length(data.aws_availability_zones.available.names), var.az_count)
}

data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true    # required for EKS IRSA & private ECR endpoints
  enable_dns_support   = true

  tags = merge(var.tags, {
    Name = "${var.name}-vpc"
    # EKS-required subnet tags (also needed for auto-discovery by the LB controller)
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  })
}

resource "aws_subnet" "private" {
  count             = local.az_count
  vpc_id            = aws_vpc.this.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 4, count.index)
  availability_zone = data.aws_availability_zones.available.names[count.index]

  # EKS requires this tag so the ALB Ingress Controller can discover subnets
  tags = merge(var.tags, {
    Name                              = "${var.name}-private-${count.index}"
    "kubernetes.io/role/internal-elb" = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  })
}

resource "aws_subnet" "public" {
  count                   = local.az_count
  vpc_id                  = aws_vpc.this.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 4, count.index + 8)
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = false   # NAT handles egress, we don't need node public IPs

  tags = merge(var.tags, {
    Name                     = "${var.name}-public-${count.index}"
    "kubernetes.io/role/elb" = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  })
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${var.name}-igw" })
}

resource "aws_eip" "nat" {
  count  = local.az_count
  domain = "vpc"
  tags   = merge(var.tags, { Name = "${var.name}-nat-eip-${count.index}" })
}

resource "aws_nat_gateway" "this" {
  count         = local.az_count
  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id
  # One NAT per AZ — costs more but avoids cross-AZ NAT traffic (which is billed)
  # and eliminates a single-AZ NAT as a blast-radius amplifier
  tags = merge(var.tags, { Name = "${var.name}-nat-${count.index}" })
}

resource "aws_route_table" "private" {
  count  = local.az_count
  vpc_id = aws_vpc.this.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.this[count.index].id
  }

  # VPN connectivity to on-premises: traffic to DC CIDR goes through VPN GW
  dynamic "route" {
    for_each = var.onprem_cidrs
    content {
      cidr_block = route.value
      gateway_id = aws_vpn_gateway.this.id
    }
  }

  tags = merge(var.tags, { Name = "${var.name}-rt-private-${count.index}" })
}

resource "aws_vpn_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${var.name}-vgw" })
}

resource "aws_route_table_association" "private" {
  count          = local.az_count
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

# VPC Flow Logs → S3 / CloudWatch Logs for security audit (CIS Benchmark 3.9)
resource "aws_flow_log" "this" {
  vpc_id          = aws_vpc.this.id
  traffic_type    = "ALL"
  iam_role_arn    = aws_iam_role.flow_log.arn
  log_destination = aws_cloudwatch_log_group.flow_log.arn
}

resource "aws_cloudwatch_log_group" "flow_log" {
  name              = "/aws/vpc/flowlogs/${var.name}"
  retention_in_days = 90    # 90-day retention satisfies SOC2 audit requirements
}

resource "aws_iam_role" "flow_log" {
  name               = "${var.name}-vpc-flow-log-role"
  assume_role_policy = data.aws_iam_policy_document.flow_log_assume.json
}

data "aws_iam_policy_document" "flow_log_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
  }
}
