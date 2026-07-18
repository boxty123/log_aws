# ------------------------------------------------------------------------------
# modules/network — VPC / Subnet / IGW / NAT / Route Table
#
# 다이어그램 대응
#   - VPC 10.0.0.0/16, 가용 영역 2a / 2c
#   - Public Subnet 10.0.0.0/24, 10.0.1.0/24  : IGW, ALB, NAT ×2
#   - Private Subnet 10.0.10.0/24, 10.0.11.0/24 : ECS Fargate API 태스크
#   - Private 아웃바운드(Firehose·CloudWatch·ECR 등)는 모두 NAT Gateway 경유
# ------------------------------------------------------------------------------

locals {
  az_count          = length(var.availability_zones)
  nat_gateway_count = var.single_nat_gateway ? 1 : local.az_count
}

# --------------------------------- VPC ---------------------------------------

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.name_prefix}-vpc"
  }
}

# ------------------------------ Subnets --------------------------------------

# Public Subnet: ALB / NAT Gateway 배치
resource "aws_subnet" "public" {
  count                   = local.az_count
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidrs[count.index]
  availability_zone       = var.availability_zones[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.name_prefix}-public-${var.availability_zones[count.index]}"
    Tier = "public"
  }
}

# Private Subnet: ECS Fargate API 태스크 배치
resource "aws_subnet" "private" {
  count             = local.az_count
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.private_subnet_cidrs[count.index]
  availability_zone = var.availability_zones[count.index]

  tags = {
    Name = "${var.name_prefix}-private-${var.availability_zones[count.index]}"
    Tier = "private"
  }
}

# --------------------------- Internet Gateway --------------------------------

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.name_prefix}-igw"
  }
}

# ------------------------------ NAT Gateway ----------------------------------
# Private Subnet의 아웃바운드(ECR pull, Firehose API 호출 등) 경로.
# 프로덕션: AZ별 1개(아웃바운드 경로도 AZ 장애 격리) / 개발: 1개(비용 절감)

resource "aws_eip" "nat" {
  count  = local.nat_gateway_count
  domain = "vpc"

  tags = {
    Name = "${var.name_prefix}-nat-eip-${count.index}"
  }

  depends_on = [aws_internet_gateway.main]
}

resource "aws_nat_gateway" "main" {
  count         = local.nat_gateway_count
  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  tags = {
    Name = "${var.name_prefix}-nat-${var.availability_zones[count.index]}"
  }

  depends_on = [aws_internet_gateway.main]
}

# ------------------------------ Route Tables ---------------------------------

# Public: 0.0.0.0/0 → IGW
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "${var.name_prefix}-rt-public"
  }
}

resource "aws_route_table_association" "public" {
  count          = local.az_count
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# Private: 0.0.0.0/0 → NAT (AZ별 라우트 테이블로 장애 격리)
resource "aws_route_table" "private" {
  count  = local.az_count
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    # single_nat_gateway = true인 경우 모든 AZ가 NAT 1개를 공유
    nat_gateway_id = aws_nat_gateway.main[var.single_nat_gateway ? 0 : count.index].id
  }

  tags = {
    Name = "${var.name_prefix}-rt-private-${var.availability_zones[count.index]}"
  }
}

resource "aws_route_table_association" "private" {
  count          = local.az_count
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}
