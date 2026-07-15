output "cluster_name" {
  description = "ECS 클러스터 이름"
  value       = aws_ecs_cluster.main.name
}

output "service_name" {
  description = "API 서비스 이름"
  value       = aws_ecs_service.api.name
}

output "api_security_group_id" {
  description = "API 태스크 Security Group ID"
  value       = aws_security_group.api.id
}
