# ------------------------------------------------------------------------------
# variables.tf — 루트 입력 변수
# ------------------------------------------------------------------------------

variable "project" {
  description = "프로젝트 이름 (리소스 네이밍 접두사)"
  type        = string
  default     = "game-log"
}

variable "environment" {
  description = "배포 환경 (dev / stg / prod)"
  type        = string
  default     = "dev"
}

variable "aws_region" {
  description = "배포 리전"
  type        = string
  default     = "ap-northeast-2"
}

# --------------------------------- 네트워크 ----------------------------------

variable "vpc_cidr" {
  description = "VPC CIDR 블록"
  type        = string
  default     = "10.0.0.0/16"
}

variable "availability_zones" {
  description = "부하 분산을 위해 사용할 가용 영역 (2개 이상)"
  type        = list(string)
  default     = ["ap-northeast-2a", "ap-northeast-2c"]
}

variable "public_subnet_cidrs" {
  description = "Public Subnet CIDR (ALB / NAT Gateway 배치)"
  type        = list(string)
  default     = ["10.0.0.0/24", "10.0.1.0/24"]
}

variable "private_subnet_cidrs" {
  description = "Private Subnet CIDR (ECS Fargate API 태스크 배치)"
  type        = list(string)
  default     = ["10.0.10.0/24", "10.0.11.0/24"]
}

variable "single_nat_gateway" {
  description = "true면 NAT Gateway 1개만 생성(개발 환경 비용 절감), false면 AZ별 1개(프로덕션 고가용성)"
  type        = bool
  default     = false
}

# ------------------------------ API (ECS Fargate) ----------------------------

variable "api_image" {
  description = "API 서버 컨테이너 이미지 URI (ECR)"
  type        = string
  default     = "123456789012.dkr.ecr.ap-northeast-2.amazonaws.com/game-log-api:latest"
}

variable "api_container_port" {
  description = "API 컨테이너 리스닝 포트"
  type        = number
  default     = 8000
}

variable "api_desired_count" {
  description = "API 태스크 기본 개수 (AZ 분산을 위해 2 이상 권장)"
  type        = number
  default     = 2
}

variable "api_cpu" {
  description = "API 태스크 CPU (1024 = 1 vCPU)"
  type        = number
  default     = 512
}

variable "api_memory" {
  description = "API 태스크 메모리 (MiB)"
  type        = number
  default     = 1024
}

# --------------------------- 로그 적재 (Firehose → S3) -----------------------

variable "firehose_buffer_interval" {
  description = "Firehose 버퍼 플러시 주기(초, 60~900). 짧을수록 준실시간, 길수록 S3 객체 수 감소"
  type        = number
  default     = 300
}

variable "firehose_buffer_size" {
  description = "Firehose 버퍼 크기(MiB, 1~128). 도달 시 주기와 무관하게 즉시 적재"
  type        = number
  default     = 64
}

variable "glacier_transition_days" {
  description = "S3 객체를 Glacier로 이동시키기까지의 일수"
  type        = number
  default     = 90
}

variable "log_expiration_days" {
  description = "로그 완전 삭제까지의 일수 (0이면 만료 없이 영구 보관)"
  type        = number
  default     = 0
}
