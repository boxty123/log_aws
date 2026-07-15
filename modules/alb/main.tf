# ------------------------------------------------------------------------------
# modules/alb — Application Load Balancer
#
#   - 두 AZ의 Public Subnet에 걸쳐 배치하여 부하 분산 / AZ 장애 대응
#   - Target Group은 Fargate(awsvpc) 특성상 ip 타입
#   - Health Check는 애플리케이션의 /healthz 엔드포인트 재사용
# ------------------------------------------------------------------------------

# ALB SG: 인터넷으로부터 HTTP/HTTPS 수신 (외부에 노출되는 유일한 지점)
resource "aws_security_group" "alb" {
  name        = "${var.name_prefix}-alb-sg"
  description = "ALB: allow HTTP/HTTPS from internet"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTP from anywhere"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS from anywhere (ACM 인증서 연결 시 사용)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.name_prefix}-alb-sg"
  }
}

resource "aws_lb" "this" {
  name               = "${var.name_prefix}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = var.public_subnet_ids

  tags = {
    Name = "${var.name_prefix}-alb"
  }
}

resource "aws_lb_target_group" "api" {
  name        = "${var.name_prefix}-api-tg"
  port        = var.target_port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip" # Fargate awsvpc 모드

  health_check {
    path                = var.health_check_path
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  # 배포 시 드레이닝 대기 시간 단축
  deregistration_delay = 30

  tags = {
    Name = "${var.name_prefix}-api-tg"
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }

  # 실서비스에서는 ACM 인증서를 발급받아 443 리스너를 추가하고,
  # 80 리스너는 HTTPS 리다이렉트로 전환하는 것을 권장합니다.
}
