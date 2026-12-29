# API, signed callers only: HTTP API -> Lambda "fp-api" -> presigned S3 POST, or a stored result (SPEC section 2, C-3).
locals {
  name = "${var.project}-api-${var.env}"
}

data "archive_file" "code" {
  type             = "zip"
  source_dir       = var.source_dir
  output_path      = "${path.root}/.terraform/${local.name}.zip"
  output_file_mode = "0644" # same zip on every machine, so the plan shows no fake code change
  excludes         = ["**/__pycache__/**"]
}

resource "aws_cloudwatch_log_group" "api" {
  name              = "/aws/lambda/${local.name}"
  retention_in_days = var.log_retention_days
}

# ---------- role: SPEC section 3 rows 1, 4, 6 and 11, nothing else ----------
resource "aws_iam_role" "api" {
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

resource "aws_iam_role_policy" "api" {
  name = "presign-and-log"
  role = aws_iam_role.api.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "PresignUploads"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = "arn:aws:s3:::${var.upload_bucket}/incoming/*"
      },
      {
        Sid      = "ReadResults"
        Effect   = "Allow"
        Action   = "dynamodb:GetItem"
        Resource = "arn:aws:dynamodb:${var.region}:${var.account_id}:table/${var.results_table}"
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

resource "aws_lambda_function" "api" {
  #checkov:skip=CKV_AWS_115:New accounts have too little quota to reserve any. The API throttle limits load.
  #checkov:skip=CKV_AWS_173:The variables are a bucket and a table name, no secrets.
  #checkov:skip=CKV_AWS_116:Called synchronously by API Gateway. A dead-letter queue only applies to async calls.
  function_name    = local.name
  role             = aws_iam_role.api.arn
  runtime          = "python3.12"
  architectures    = ["arm64"]
  handler          = "fp.api.handler"
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  memory_size      = 256
  timeout          = 10

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = { UPLOAD_BUCKET = var.upload_bucket, RESULTS_TABLE = var.results_table }
  }

  depends_on = [aws_cloudwatch_log_group.api, aws_iam_role_policy.api]
}

# ---------- HTTP API ----------
resource "aws_apigatewayv2_api" "api" {
  name          = local.name
  protocol_type = "HTTP"
}

resource "aws_apigatewayv2_integration" "api" {
  api_id                 = aws_apigatewayv2_api.api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.api.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "create_upload" {
  api_id             = aws_apigatewayv2_api.api.id
  route_key          = "POST /uploads"
  target             = "integrations/${aws_apigatewayv2_integration.api.id}"
  authorization_type = "AWS_IAM" # a link can be reused until it expires, so strangers must not get one
}

resource "aws_apigatewayv2_route" "read_upload" {
  api_id             = aws_apigatewayv2_api.api.id
  route_key          = "GET /uploads/{id}"
  target             = "integrations/${aws_apigatewayv2_integration.api.id}"
  authorization_type = "AWS_IAM"
}

resource "aws_apigatewayv2_stage" "default" {
  #checkov:skip=CKV_AWS_76:Access logs need account-wide log-delivery permissions for CI. The Lambda logs each upload instead.
  api_id      = aws_apigatewayv2_api.api.id
  name        = "$default"
  auto_deploy = true

  # Cost guard: extra requests get HTTP 429 before they reach Lambda.
  default_route_settings {
    throttling_rate_limit  = var.requests_per_second
    throttling_burst_limit = var.request_burst
  }
}

resource "aws_lambda_permission" "api_gateway" {
  statement_id  = "AllowHttpApi"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.api.execution_arn}/*/POST/uploads"
}

resource "aws_lambda_permission" "read_upload" {
  statement_id  = "AllowHttpApiRead"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.api.execution_arn}/*/GET/uploads/{id}"
}
