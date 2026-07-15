variable "name_prefix" {
  description = "리소스 네이밍 접두사 (project-environment)"
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR 블록"
  type        = string
}

variable "availability_zones" {
  description = "사용할 가용 영역 목록"
  type        = list(string)
}

variable "public_subnet_cidrs" {
  description = "Public Subnet CIDR 목록 (AZ 순서와 일치)"
  type        = list(string)
}

variable "private_subnet_cidrs" {
  description = "Private Subnet CIDR 목록 (AZ 순서와 일치)"
  type        = list(string)
}

variable "single_nat_gateway" {
  description = "NAT Gateway를 1개만 생성할지 여부"
  type        = bool
  default     = false
}

variable "aws_region" {
  description = "S3 Endpoint 서비스 이름 구성에 사용"
  type        = string
}
