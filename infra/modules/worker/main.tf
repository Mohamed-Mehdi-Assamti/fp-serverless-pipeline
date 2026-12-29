# Job queue -> Lambda "fp-worker" -> results table (SPEC section 2).
locals {
  name = "${var.project}-worker-${var.env}"
}

data "archive_file" "code" {
  type             = "zip"
  source_dir       = var.source_dir
  output_path      = "${path.root}/.terraform/${local.name}.zip"
  output_file_mode = "0644" # same zip on every machine, so the plan shows no fake code change
  excludes         = ["**/__pycache__/**"]
}

resource "aws_cloudwatch_log_group" "worker" {
  name              = "/aws/lambda/${local.name}"
  retention_in_days = var.log_retention_days
}

# ---------- role: SPEC section 3 rows 2 to 5 and 11, nothing else ----------
resource "aws_iam_role" "worker" {
  name                 = local.name
  path                 = "/${var.project}-workloads/"
  permissions_boundary = var.permissions_boundary_arn
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "worker" {
  name = "process-uploads"
  role = aws_iam_role.worker.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadUploads"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "arn:aws:s3:::${var.upload_bucket}/incoming/*"
      },
      {
        Sid      = "SaveResults"
        Effect   = "Allow"
        Action   = "dynamodb:PutItem"
        Resource = "arn:aws:dynamodb:${var.region}:${var.account_id}:table/${var.results_table}"
      },
      {
        Sid      = "TakeJobs"
        Effect   = "Allow"
        Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes", "sqs:ChangeMessageVisibility"]
        Resource = "arn:aws:sqs:${var.region}:${var.account_id}:${var.jobs_queue_name}"
      },
      {
        Sid       = "SendTraces"
        Effect    = "Allow"
        Action    = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
        Resource  = "*" # IAM knows no resource for these actions, so the region is the only limit
        Condition = { StringEquals = { "aws:RequestedRegion" = var.region } }
      },
      {
        Sid      = "WriteOwnLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:${var.region}:${var.account_id}:log-group:/aws/lambda/${local.name}:*"
      }
    ]
  })
}

resource "aws_lambda_function" "worker" {
  #checkov:skip=CKV_AWS_115:New accounts have too little quota to reserve any. maximum_concurrency below limits load.
  #checkov:skip=CKV_AWS_116:Failed jobs go to the dead-letter queue of the job queue. This setting only covers async calls.
  #checkov:skip=CKV_AWS_173:The only variable is a table name, no secret.
  function_name    = local.name
  role             = aws_iam_role.worker.arn
  runtime          = "python3.12"
  architectures    = ["arm64"]
  handler          = "fp.worker.handler"
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  memory_size      = 1024 # also buys CPU: the slowest 10 MB file must finish well inside the timeout
  timeout          = var.timeout_seconds

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = { RESULTS_TABLE = var.results_table }
  }

  depends_on = [aws_cloudwatch_log_group.worker, aws_iam_role_policy.worker]
}

resource "aws_lambda_event_source_mapping" "jobs" {
  event_source_arn        = var.jobs_queue_arn
  function_name           = aws_lambda_function.worker.arn
  batch_size              = 1 # one 10 MB file at a time, so one bad file never delays others
  function_response_types = ["ReportBatchItemFailures"]

  # Cost guard: at most 2 workers at once (the minimum AWS allows here). The rest waits in the queue.
  scaling_config {
    maximum_concurrency = 2
  }
}
