variable "name_prefix" {
  description = "리소스 네이밍 접두사"
  type        = string
}

variable "vpc_id" {
  description = "ALB / Target Group을 배치할 VPC ID"
  type        = string
}

variable "public_subnet_ids" {
  description = "ALB를 배치할 Public Subnet ID 목록 (2개 AZ)"
  type        = list(string)
}

variable "target_port" {
  description = "Target Group 포트 (API 컨테이너 포트)"
  type        = number
  default     = 8000
}

variable "health_check_path" {
  description = "헬스체크 경로"
  type        = string
  default     = "/healthz"
}
