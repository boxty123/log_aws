output "firehose_stream_name" {
  description = "Firehose Delivery Stream 이름 (API 환경변수로 주입)"
  value       = aws_kinesis_firehose_delivery_stream.logs.name
}

output "firehose_stream_arn" {
  description = "Firehose Delivery Stream ARN (API IAM 최소 권한 Resource)"
  value       = aws_kinesis_firehose_delivery_stream.logs.arn
}

output "log_bucket_name" {
  description = "로그 저장 S3 버킷 이름"
  value       = aws_s3_bucket.logs.bucket
}

output "log_bucket_arn" {
  description = "로그 저장 S3 버킷 ARN"
  value       = aws_s3_bucket.logs.arn
}
