variable "name_prefix" {
  description = "리소스 네이밍 접두사"
  type        = string
}

variable "firehose_buffer_interval" {
  description = "Firehose 버퍼 플러시 주기(초, 60~900)"
  type        = number
  default     = 300
}

variable "firehose_buffer_size" {
  description = "Firehose 버퍼 크기(MiB, 1~128)"
  type        = number
  default     = 64
}

variable "glacier_transition_days" {
  description = "S3 → Glacier 전환까지의 일수"
  type        = number
  default     = 90
}

variable "log_expiration_days" {
  description = "로그 완전 삭제까지의 일수 (0이면 영구 보관)"
  type        = number
  default     = 0
}
