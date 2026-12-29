# Upload bucket -> job queue -> (after 3 failed tries) dead-letter queue. SPEC section 2, section 3 row 7.
locals {
  deny_insecure_transport = {
    Sid       = "DenyInsecureTransport"
    Effect    = "Deny"
    Principal = "*"
    Action    = "sqs:*"
    Condition = { Bool = { "aws:SecureTransport" = "false" } }
  }
}

resource "aws_sqs_queue" "dead_letters" {
  name                      = "${var.project}-jobs-dlq-${var.env}"
  message_retention_seconds = 1209600 # 14 days, the maximum. The file itself is gone after 7 days (SPEC C-7)
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue" "jobs" {
  name                       = "${var.project}-jobs-${var.env}"
  message_retention_seconds  = 604800 # 7 days, as long as the file itself exists (SPEC C-7)
  visibility_timeout_seconds = var.visibility_timeout_seconds
  sqs_managed_sse_enabled    = true

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead_letters.arn
    maxReceiveCount     = 3
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "dead_letters" {
  queue_url = aws_sqs_queue.dead_letters.url
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.jobs.arn]
  })
}

resource "aws_sqs_queue_policy" "jobs" {
  queue_url = aws_sqs_queue.jobs.url
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "OnlyOurUploadBucket"
        Effect    = "Allow"
        Principal = { Service = "s3.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.jobs.arn
        Condition = {
          ArnEquals    = { "aws:SourceArn" = "arn:aws:s3:::${var.upload_bucket}" }
          StringEquals = { "aws:SourceAccount" = var.account_id }
        }
      },
      merge(local.deny_insecure_transport, { Resource = aws_sqs_queue.jobs.arn })
    ]
  })
}

resource "aws_sqs_queue_policy" "dead_letters" {
  queue_url = aws_sqs_queue.dead_letters.url
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [merge(local.deny_insecure_transport, { Resource = aws_sqs_queue.dead_letters.arn })]
  })
}

resource "aws_s3_bucket_notification" "uploads" {
  bucket = var.upload_bucket

  queue {
    queue_arn     = aws_sqs_queue.jobs.arn
    events        = ["s3:ObjectCreated:*"]
    filter_prefix = "incoming/"
  }

  depends_on = [aws_sqs_queue_policy.jobs] # S3 sends a test message when this is created
}
