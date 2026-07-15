# ------------------------------------------------------------------------------
# outputs.tf — 루트 출력 (모듈 출력 재노출)
# ------------------------------------------------------------------------------

output "api_endpoint" {
  description = "API 엔드포인트 — http://<dns>/api/v1/logs"
  value       = "http://${module.alb.alb_dns_name}"
}

output "vpc_id" {
  description = "생성된 VPC ID"
  value       = module.network.vpc_id
}

output "public_subnet_ids" {
  description = "Public Subnet ID 목록"
  value       = module.network.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private Subnet ID 목록"
  value       = module.network.private_subnet_ids
}

output "ecs_cluster_name" {
  description = "ECS 클러스터 이름"
  value       = module.ecs_api.cluster_name
}

output "firehose_stream_name" {
  description = "로그 적재 Firehose 스트림 이름"
  value       = module.log_delivery.firehose_stream_name
}

output "log_bucket_name" {
  description = "로그 저장 S3 버킷 이름"
  value       = module.log_delivery.log_bucket_name
}
