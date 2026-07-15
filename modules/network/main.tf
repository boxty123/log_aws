# ------------------------------------------------------------------------------
# modules/network — VPC / Subnet / IGW / NAT / Route Table / S3 VPC Endpoint
#
# 다이어그램 대응
#   - VPC 10.0.0.0/16, 가용 영역 2a / 2c
#   - Public Subnet 10.0.0.0/24, 10.0.1.0/24  : IGW, ALB, NAT ×2
#   - Private Subnet 10.0.10.0/24, 10.0.11.0/24 : ECS Fargate API 태스크
#   - S3 Gateway Endpoint : Private Subnet → S3 트래픽을 NAT 없이 AWS 내부망으로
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

# --------------------------- S3 Gateway Endpoint ------------------------------
# 다이어그램의 "S3 endpoint".
# Private Subnet에서 S3로 가는 트래픽을 NAT를 거치지 않고 AWS 내부망으로 직결
# → NAT 데이터 처리 비용 절감 (설계 원칙 1: 비용 효율).
# Gateway 타입 Endpoint는 무료입니다.
# (참고: Firehose → S3 적재 자체는 AWS 관리형 경로로 이루어지며,
#  이 Endpoint는 VPC 내부 리소스가 S3에 직접 접근할 때의 경로를 최적화합니다.)

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = aws_route_table.private[*].id

  tags = {
    Name = "${var.name_prefix}-s3-endpoint"
  }
}
