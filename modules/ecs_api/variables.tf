variable "name_prefix" {
  description = "리소스 네이밍 접두사"
  type        = string
}

variable "aws_region" {
  description = "awslogs 드라이버 및 환경변수 주입에 사용"
  type        = string
}

variable "vpc_id" {
  description = "API SG를 생성할 VPC ID"
  type        = string
}

variable "private_subnet_ids" {
  description = "API 태스크를 배치할 Private Subnet ID 목록 (2개 AZ)"
  type        = list(string)
}

variable "alb_security_group_id" {
  description = "ALB SG ID — API SG의 인바운드 소스 (SG 참조 기반 최소 권한)"
  type        = string
}

variable "target_group_arn" {
  description = "ALB Target Group ARN"
  type        = string
}

variable "api_image" {
  description = "API 컨테이너 이미지 URI"
  type        = string
}

variable "api_container_port" {
  description = "API 컨테이너 포트"
  type        = number
  default     = 8000
}

variable "api_desired_count" {
  description = "API 태스크 기본 개수"
  type        = number
  default     = 2
}

variable "api_max_count" {
  description = "Auto Scaling 최대 태스크 수"
  type        = number
  default     = 6
}

variable "api_cpu" {
  description = "태스크 CPU (1024 = 1 vCPU)"
  type        = number
  default     = 512
}

variable "api_memory" {
  description = "태스크 메모리 (MiB)"
  type        = number
  default     = 1024
}

variable "firehose_stream_name" {
  description = "로그 전송 대상 Firehose 스트림 이름 (컨테이너 환경변수로 주입)"
  type        = string
}

variable "firehose_stream_arn" {
  description = "Firehose 스트림 ARN (IAM 최소 권한 Resource 지정)"
  type        = string
}
