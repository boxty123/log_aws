# ------------------------------------------------------------------------------
# main.tf — 모듈 조립 (아키텍처 다이어그램과 1:1 대응)
#
#   Client → IGW → [ALB] → [ECS Fargate API] → [Firehose] → [S3] → (+90d) Glacier
#             └─ network 모듈 ─┘   └ ecs_api ┘   └──── log_delivery ────┘
#
#   모듈 구성
#     network      : VPC, Public/Private Subnet ×2AZ, IGW, NAT, S3 VPC Endpoint
#     alb          : Application Load Balancer, Target Group(/healthz), Listener
#     ecs_api      : ECS 클러스터, Fargate API 태스크/서비스, IAM, Auto Scaling
#     log_delivery : Firehose Delivery Stream, S3 버킷, Glacier Lifecycle
# ------------------------------------------------------------------------------

locals {
  name_prefix = "${var.project}-${var.environment}"
}

module "network" {
  source = "./modules/network"

  name_prefix          = local.name_prefix
  vpc_cidr             = var.vpc_cidr
  availability_zones   = var.availability_zones
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
  single_nat_gateway   = var.single_nat_gateway
  aws_region           = var.aws_region
}

module "log_delivery" {
  source = "./modules/log_delivery"

  name_prefix              = local.name_prefix
  firehose_buffer_interval = var.firehose_buffer_interval
  firehose_buffer_size     = var.firehose_buffer_size
  glacier_transition_days  = var.glacier_transition_days
  log_expiration_days      = var.log_expiration_days
}

module "alb" {
  source = "./modules/alb"

  name_prefix        = local.name_prefix
  vpc_id             = module.network.vpc_id
  public_subnet_ids  = module.network.public_subnet_ids
  target_port        = var.api_container_port
  health_check_path  = "/healthz"
}

module "ecs_api" {
  source = "./modules/ecs_api"

  name_prefix        = local.name_prefix
  aws_region         = var.aws_region
  vpc_id             = module.network.vpc_id
  private_subnet_ids = module.network.private_subnet_ids

  alb_security_group_id = module.alb.alb_security_group_id
  target_group_arn      = module.alb.target_group_arn

  api_image          = var.api_image
  api_container_port = var.api_container_port
  api_desired_count  = var.api_desired_count
  api_cpu            = var.api_cpu
  api_memory         = var.api_memory

  # API가 로그를 전송(send)할 Firehose 스트림
  firehose_stream_name = module.log_delivery.firehose_stream_name
  firehose_stream_arn  = module.log_delivery.firehose_stream_arn

  # ALB Listener → Target Group 연결이 완료된 뒤 ECS 서비스가 생성되도록 보장
  depends_on = [module.alb]
}
