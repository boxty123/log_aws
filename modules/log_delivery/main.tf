# ------------------------------------------------------------------------------
# modules/log_delivery — Firehose → S3 → (+90d) Glacier
#
#   로컬 구현의 "Redis Streams 버퍼 + Consumer 배치 적재"를
#   Firehose 하나가 관리형으로 대체합니다. (README 2-2 참고)
#
#   - Firehose: 버퍼 조건(크기/시간) 충족 시 GZIP 압축 후 S3에 자동 적재
#   - S3: 날짜 파티셔닝(year/month/day) prefix → 추후 Athena 분석 대비
#   - Lifecycle: 90일 경과 객체를 Glacier로 자동 전환 (비용 효율)
# ------------------------------------------------------------------------------

# ------------------------------- S3 버킷 --------------------------------------

resource "aws_s3_bucket" "logs" {
  bucket_prefix = "${var.name_prefix}-logs-"

  tags = {
    Name = "${var.name_prefix}-logs"
  }
}

# 퍼블릭 액세스 전면 차단
resource "aws_s3_bucket_public_access_block" "logs" {
  bucket = aws_s3_bucket.logs.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# 저장 시 암호화 (SSE-S3)
resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# 다이어그램의 "+90 days → Glacier" 흐름
resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    id     = "archive-to-glacier"
    status = "Enabled"

    filter {
      prefix = "logs/"
    }

    transition {
      days          = var.glacier_transition_days # 기본 90일
      storage_class = "GLACIER"
    }

    # log_expiration_days > 0 인 경우에만 만료 규칙 적용 (기본: 영구 보관)
    dynamic "expiration" {
      for_each = var.log_expiration_days > 0 ? [1] : []
      content {
        days = var.log_expiration_days
      }
    }
  }

  # Firehose 적재 실패 레코드는 원인 분석 후 재처리하므로 짧게 보관
  rule {
    id     = "expire-error-records"
    status = "Enabled"

    filter {
      prefix = "errors/"
    }

    expiration {
      days = 30
    }
  }
}

# ---------------------------- Firehose IAM 역할 -------------------------------

data "aws_iam_policy_document" "firehose_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["firehose.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "firehose" {
  name               = "${var.name_prefix}-firehose-role"
  assume_role_policy = data.aws_iam_policy_document.firehose_assume.json
}

# Firehose가 대상 버킷에 쓰기 위한 최소 권한
resource "aws_iam_role_policy" "firehose_s3" {
  name = "s3-delivery"
  role = aws_iam_role.firehose.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:AbortMultipartUpload",
          "s3:GetBucketLocation",
          "s3:GetObject",
          "s3:ListBucket",
          "s3:ListBucketMultipartUploads",
          "s3:PutObject"
        ]
        Resource = [
          aws_s3_bucket.logs.arn,
          "${aws_s3_bucket.logs.arn}/*"
        ]
      },
      # 적재 성공/실패 로그를 CloudWatch Logs에 기록 (cloudwatch_logging_options 대응)
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.firehose.arn}:*"
      }
    ]
  })
}

# ------------------------- Firehose Delivery Stream ---------------------------

resource "aws_kinesis_firehose_delivery_stream" "logs" {
  name        = "${var.name_prefix}-delivery-stream"
  destination = "extended_s3"

  extended_s3_configuration {
    role_arn   = aws_iam_role.firehose.arn
    bucket_arn = aws_s3_bucket.logs.arn

    # 버퍼 조건: 크기(MiB) 또는 시간(초) 중 먼저 충족되는 시점에 적재
    buffering_size     = var.firehose_buffer_size
    buffering_interval = var.firehose_buffer_interval

    # 저장 비용 절감 + Athena 스캔 비용 절감
    compression_format = "GZIP"

    # 날짜 파티셔닝 → 추후 Athena/Glue 분석 시 파티션 프루닝 가능
    prefix              = "logs/year=!{timestamp:yyyy}/month=!{timestamp:MM}/day=!{timestamp:dd}/"
    error_output_prefix = "errors/!{firehose:error-output-type}/year=!{timestamp:yyyy}/month=!{timestamp:MM}/day=!{timestamp:dd}/"

    cloudwatch_logging_options {
      enabled         = true
      log_group_name  = aws_cloudwatch_log_group.firehose.name
      log_stream_name = "s3-delivery"
    }
  }

  tags = {
    Name = "${var.name_prefix}-delivery-stream"
  }
}

resource "aws_cloudwatch_log_group" "firehose" {
  name              = "/aws/kinesisfirehose/${var.name_prefix}-delivery-stream"
  retention_in_days = 30
}
