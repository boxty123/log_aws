output "alb_dns_name" {
  description = "API 엔드포인트 (ALB DNS)"
  value       = aws_lb.this.dns_name
}

output "alb_security_group_id" {
  description = "ALB Security Group ID (API 태스크 SG의 인바운드 소스로 사용)"
  value       = aws_security_group.alb.id
}

output "target_group_arn" {
  description = "API Target Group ARN"
  value       = aws_lb_target_group.api.arn
}

output "http_listener_arn" {
  description = "HTTP Listener ARN (ECS 서비스의 배포 순서 보장에 사용)"
  value       = aws_lb_listener.http.arn
}
