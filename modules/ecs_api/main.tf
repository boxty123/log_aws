# ------------------------------------------------------------------------------
# modules/ecs_api — ECS Fargate API 서버
#
#   - 태스크는 Private Subnet에 배치 (assign_public_ip = false)
#   - IAM 최소 권한: API 태스크는 지정된 Firehose 스트림에 대한 PutRecord*만 허용
# ------------------------------------------------------------------------------

resource "aws_ecs_cluster" "main" {
  name = "${var.name_prefix}-cluster"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

# ------------------------------ CloudWatch Logs ------------------------------

resource "aws_cloudwatch_log_group" "api" {
  name              = "/ecs/${var.name_prefix}/api"
  retention_in_days = 30
}

# ------------------------------ Security Group -------------------------------

# API 태스크: ALB로부터의 트래픽만 수신
resource "aws_security_group" "api" {
  name        = "${var.name_prefix}-api-sg"
  description = "ECS API tasks: allow traffic from ALB only"
  vpc_id      = var.vpc_id

  ingress {
    description     = "App port from ALB"
    from_port       = var.api_container_port
    to_port         = var.api_container_port
    protocol        = "tcp"
    security_groups = [var.alb_security_group_id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.name_prefix}-api-sg"
  }
}

# --------------------------------- IAM ---------------------------------------

data "aws_iam_policy_document" "ecs_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# 실행 역할: ECR pull + Firehose PutRecord 허용 (최소 권한)
resource "aws_iam_role" "task_execution" {
  name               = "${var.name_prefix}-task-execution-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

resource "aws_iam_role_policy_attachment" "task_execution" {
  role       = aws_iam_role.task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# 태스크 역할: 지정된 Firehose 스트림에 레코드 전송만 허용 (최소 권한)
resource "aws_iam_role" "api_task" {
  name               = "${var.name_prefix}-api-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
}

resource "aws_iam_role_policy" "api_firehose_put" {
  name = "firehose-put-only"
  role = aws_iam_role.api_task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "firehose:PutRecord",
          "firehose:PutRecordBatch"
        ]
        Resource = var.firehose_stream_arn
      }
    ]
  })
}

# ----------------------------- Task Definition -------------------------------

resource "aws_ecs_task_definition" "api" {
  family                   = "${var.name_prefix}-api"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.api_cpu
  memory                   = var.api_memory
  execution_role_arn       = aws_iam_role.task_execution.arn
  task_role_arn            = aws_iam_role.api_task.arn

  container_definitions = jsonencode([
    {
      name      = "api"
      image     = var.api_image
      essential = true
      portMappings = [
        {
          containerPort = var.api_container_port
          protocol      = "tcp"
        }
      ]
      environment = [
        # 애플리케이션이 send(PutRecord) 대상 스트림을 알 수 있도록 주입
        { name = "FIREHOSE_STREAM_NAME", value = var.firehose_stream_name },
        { name = "AWS_REGION", value = var.aws_region }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.api.name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "api"
        }
      }
    }
  ])
}

# -------------------------------- Service ------------------------------------

resource "aws_ecs_service" "api" {
  name            = "${var.name_prefix}-api-svc"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.api.arn
  desired_count   = var.api_desired_count
  launch_type     = "FARGATE"

  # ALB 헬스체크 통과까지 유예 시간 부여 (부팅 지연 시 태스크 강제 종료 방지)
  health_check_grace_period_seconds = 60

  network_configuration {
    subnets          = var.private_subnet_ids # 두 AZ에 자동 분산 배치
    security_groups  = [aws_security_group.api.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = var.target_group_arn
    container_name   = "api"
    container_port   = var.api_container_port
  }

  # 롤링 배포 중에도 최소 100% 용량 유지
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  # Listener → Target Group 연결 이후 서비스가 생성되도록,
  # 루트 main.tf에서 module 단위 depends_on = [module.alb]로 순서를 보장합니다.

  # Auto Scaling이 조정한 desired_count를 apply 시 되돌리지 않도록 무시
  lifecycle {
    ignore_changes = [desired_count]
  }
}

# ------------------------------ Auto Scaling ----------------------------------

resource "aws_appautoscaling_target" "api" {
  max_capacity       = var.api_max_count
  min_capacity       = var.api_desired_count
  resource_id        = "service/${aws_ecs_cluster.main.name}/${aws_ecs_service.api.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

resource "aws_appautoscaling_policy" "api_cpu" {
  name               = "${var.name_prefix}-api-cpu-scaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.api.resource_id
  scalable_dimension = aws_appautoscaling_target.api.scalable_dimension
  service_namespace  = aws_appautoscaling_target.api.service_namespace

  target_tracking_scaling_policy_configuration {
    target_value = 60 # 평균 CPU 60% 유지

    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}
