# M1 rules from SPEC.md, checked on the plan. Runs offline with fake credentials.
#   terraform -chdir=infra/envs/dev test

provider "aws" {
  region                      = "eu-west-3"
  access_key                  = "fake"
  secret_key                  = "fake"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

override_data {
  target = data.aws_caller_identity.current
  values = { account_id = "111111111111" }
}

variables {
  project            = "fp"
  env                = "dev"
  region             = "eu-west-3"
  log_retention_days = 14
}

run "storage" {
  command = plan
  module {
    source = "../../modules/storage"
  }
  variables {
    account_id = "111111111111"
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.uploads.block_public_acls,
      aws_s3_bucket_public_access_block.uploads.block_public_policy,
      aws_s3_bucket_public_access_block.uploads.ignore_public_acls,
      aws_s3_bucket_public_access_block.uploads.restrict_public_buckets,
    ])
    error_message = "AC-3: the upload bucket must block all public access."
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.uploads.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "AC-3: the upload bucket must have default encryption."
  }

  assert {
    condition = anytrue([
      for r in aws_s3_bucket_lifecycle_configuration.uploads.rule :
      r.status == "Enabled" && try(one(r.filter).prefix, "") == "incoming/" && try(one(r.expiration).days, 0) == 7
    ])
    error_message = "C-7: files under incoming/ expire after 7 days."
  }

  assert {
    condition     = one(aws_s3_bucket_ownership_controls.uploads.rule).object_ownership == "BucketOwnerEnforced"
    error_message = "AC-3: object ACLs must stay off."
  }

  assert {
    condition = [
      for s in jsondecode(aws_s3_bucket_policy.uploads.policy).Statement : [s.Effect, s.Action, s.Condition.Bool["aws:SecureTransport"]]
    ] == [["Deny", "s3:*", "false"]]
    error_message = "The bucket policy must only deny plain-HTTP access."
  }
}

run "api" {
  command = plan
  module {
    source = "../../modules/api"
  }
  override_resource {
    target          = aws_apigatewayv2_api.api
    override_during = plan
    values          = { execution_arn = "arn:aws:execute-api:eu-west-3:111111111111:abc" }
  }
  variables {
    account_id               = "111111111111"
    source_dir               = "../../../app/src"
    upload_bucket            = "fp-uploads-111111111111-dev"
    results_table            = "fp-results-dev"
    permissions_boundary_arn = "arn:aws:iam::111111111111:policy/fp-workload-boundary"
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.api.policy).Statement == [
      { Sid = "PresignUploads", Effect = "Allow", Action = "s3:PutObject", Resource = "arn:aws:s3:::fp-uploads-111111111111-dev/incoming/*" },
      { Sid = "ReadResults", Effect = "Allow", Action = "dynamodb:GetItem", Resource = "arn:aws:dynamodb:eu-west-3:111111111111:table/fp-results-dev" },
      { Sid = "SendTraces", Effect = "Allow", Action = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"], Resource = "*", Condition = { StringEquals = { "aws:RequestedRegion" = "eu-west-3" } } },
      { Sid = "WriteOwnLogs", Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "arn:aws:logs:eu-west-3:111111111111:log-group:/aws/lambda/fp-api-dev:*" },
    ]
    error_message = "Section 3 rows 1, 4, 6 and 11: fp-api may only presign uploads, read results, write its logs and send traces."
  }

  assert {
    condition     = aws_iam_role.api.permissions_boundary == var.permissions_boundary_arn && aws_iam_role.api.path == "/fp-workloads/"
    error_message = "Section 3 row 10: the role needs the workload boundary and path."
  }

  assert {
    condition     = aws_cloudwatch_log_group.api.retention_in_days == 14
    error_message = "C-2: log retention must follow log_retention_days."
  }

  assert {
    condition     = one(aws_apigatewayv2_stage.default.default_route_settings).throttling_rate_limit <= 1 && one(aws_apigatewayv2_stage.default.default_route_settings).throttling_burst_limit <= 5
    error_message = "The API must stay throttled."
  }

  assert {
    condition     = aws_apigatewayv2_route.create_upload.authorization_type == "AWS_IAM" && aws_apigatewayv2_route.read_upload.authorization_type == "AWS_IAM"
    error_message = "Only signed callers may get an upload link or read a result."
  }

  assert {
    condition     = length(aws_lambda_function.api.vpc_config) == 0 && one(aws_lambda_function.api.tracing_config).mode == "Active"
    error_message = "C-1: Lambda stays outside a VPC. Tracing must be on."
  }

  assert {
    condition     = aws_lambda_permission.api_gateway.source_arn == "arn:aws:execute-api:eu-west-3:111111111111:abc/*/POST/uploads" && aws_lambda_permission.read_upload.source_arn == "arn:aws:execute-api:eu-west-3:111111111111:abc/*/GET/uploads/{id}"
    error_message = "Only our two routes may call the function."
  }
}

run "queue" {
  command = plan
  module {
    source = "../../modules/queue"
  }
  override_resource {
    target          = aws_sqs_queue.jobs
    override_during = plan
    values          = { arn = "arn:aws:sqs:eu-west-3:111111111111:fp-jobs-dev", url = "https://sqs/jobs" }
  }
  override_resource {
    target          = aws_sqs_queue.dead_letters
    override_during = plan
    values          = { arn = "arn:aws:sqs:eu-west-3:111111111111:fp-jobs-dlq-dev", url = "https://sqs/dlq" }
  }
  variables {
    account_id                 = "111111111111"
    upload_bucket              = "fp-uploads-111111111111-dev"
    visibility_timeout_seconds = 60
  }

  assert {
    condition = jsondecode(aws_sqs_queue.jobs.redrive_policy) == {
      deadLetterTargetArn = "arn:aws:sqs:eu-west-3:111111111111:fp-jobs-dlq-dev"
      maxReceiveCount     = 3
    }
    error_message = "AC-6: a job goes to the dead-letter queue after 3 tries."
  }

  assert {
    condition = jsondecode(aws_sqs_queue_policy.jobs.policy).Statement[0] == {
      Sid       = "OnlyOurUploadBucket"
      Effect    = "Allow"
      Principal = { Service = "s3.amazonaws.com" }
      Action    = "sqs:SendMessage"
      Resource  = "arn:aws:sqs:eu-west-3:111111111111:fp-jobs-dev"
      Condition = {
        ArnEquals    = { "aws:SourceArn" = "arn:aws:s3:::fp-uploads-111111111111-dev" }
        StringEquals = { "aws:SourceAccount" = "111111111111" }
      }
    }
    error_message = "Section 3 row 7: only our upload bucket may send jobs."
  }

  assert {
    condition     = one(aws_s3_bucket_notification.uploads.queue).filter_prefix == "incoming/"
    error_message = "Only files under incoming/ may become jobs."
  }

  assert {
    condition = alltrue([
      for policy in [aws_sqs_queue_policy.jobs.policy, aws_sqs_queue_policy.dead_letters.policy] :
      one([for s in jsondecode(policy).Statement : s if s.Effect == "Deny"]).Condition == { Bool = { "aws:SecureTransport" = "false" } }
    ])
    error_message = "Both queues must refuse unencrypted connections."
  }

  assert {
    condition     = length(jsondecode(aws_sqs_queue_policy.jobs.policy).Statement) == 2 && length(jsondecode(aws_sqs_queue_policy.dead_letters.policy).Statement) == 1
    error_message = "No extra statement may let someone else use a queue."
  }

  assert {
    condition     = aws_sqs_queue.jobs.message_retention_seconds == 7 * 86400 && aws_sqs_queue.dead_letters.message_retention_seconds > aws_sqs_queue.jobs.message_retention_seconds
    error_message = "C-7: a job must wait as long as its file exists, and the dead-letter queue longer than that."
  }

  assert {
    condition     = aws_sqs_queue.jobs.sqs_managed_sse_enabled && aws_sqs_queue.dead_letters.sqs_managed_sse_enabled
    error_message = "Both queues must be encrypted."
  }

  assert {
    condition = jsondecode(aws_sqs_queue_redrive_allow_policy.dead_letters.redrive_allow_policy) == {
      redrivePermission = "byQueue"
      sourceQueueArns   = ["arn:aws:sqs:eu-west-3:111111111111:fp-jobs-dev"]
    }
    error_message = "Only the job queue may use this dead-letter queue."
  }
}

run "results" {
  command = plan
  module {
    source = "../../modules/results"
  }

  assert {
    condition     = aws_dynamodb_table.results.name == "fp-results-dev" && aws_dynamodb_table.results.hash_key == "upload_id" && aws_dynamodb_table.results.billing_mode == "PAY_PER_REQUEST"
    error_message = "Section 2 and 4: one item per upload, and no cost while nothing is uploaded."
  }
}

run "worker" {
  command = plan
  module {
    source = "../../modules/worker"
  }
  variables {
    account_id               = "111111111111"
    source_dir               = "../../../app/src"
    upload_bucket            = "fp-uploads-111111111111-dev"
    jobs_queue_arn           = "arn:aws:sqs:eu-west-3:111111111111:fp-jobs-dev"
    jobs_queue_name          = "fp-jobs-dev"
    results_table            = "fp-results-dev"
    permissions_boundary_arn = "arn:aws:iam::111111111111:policy/fp-workload-boundary"
    timeout_seconds          = 10
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.worker.policy).Statement == [
      { Sid = "ReadUploads", Effect = "Allow", Action = "s3:GetObject", Resource = "arn:aws:s3:::fp-uploads-111111111111-dev/incoming/*" },
      { Sid = "SaveResults", Effect = "Allow", Action = "dynamodb:PutItem", Resource = "arn:aws:dynamodb:eu-west-3:111111111111:table/fp-results-dev" },
      { Sid = "TakeJobs", Effect = "Allow", Action = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes", "sqs:ChangeMessageVisibility"], Resource = "arn:aws:sqs:eu-west-3:111111111111:fp-jobs-dev" },
      { Sid = "SendTraces", Effect = "Allow", Action = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"], Resource = "*", Condition = { StringEquals = { "aws:RequestedRegion" = "eu-west-3" } } },
      { Sid = "WriteOwnLogs", Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "arn:aws:logs:eu-west-3:111111111111:log-group:/aws/lambda/fp-worker-dev:*" },
    ]
    error_message = "Section 3 rows 2 to 5 and 11: fp-worker may only read uploads, save results, take jobs, write its logs and send traces."
  }

  assert {
    condition     = aws_iam_role.worker.permissions_boundary == var.permissions_boundary_arn && aws_iam_role.worker.path == "/fp-workloads/"
    error_message = "Section 3 row 10: the role needs the workload boundary and path."
  }

  assert {
    condition     = one(aws_lambda_event_source_mapping.jobs.scaling_config).maximum_concurrency == 2 && aws_lambda_event_source_mapping.jobs.batch_size == 1 && aws_lambda_event_source_mapping.jobs.function_response_types == toset(["ReportBatchItemFailures"])
    error_message = "The worker must stay limited to 2 at once, take one job at a time and report single failed jobs."
  }

  assert {
    condition     = length(aws_lambda_function.worker.vpc_config) == 0 && aws_cloudwatch_log_group.worker.retention_in_days == 14 && one(aws_lambda_function.worker.tracing_config).mode == "Active"
    error_message = "C-1 and C-2: no VPC, and log retention must follow log_retention_days. Tracing must be on."
  }
}

run "alerts" {
  command = plan
  module {
    source = "../../modules/alerts"
  }
  variables {
    jobs_queue_name        = "fp-jobs-dev"
    dead_letter_queue_name = "fp-jobs-dlq-dev"
    alerts_topic_arn       = "arn:aws:sns:eu-west-3:111111111111:fp-alerts"
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.dead_letters.namespace == "AWS/SQS" &&
      aws_cloudwatch_metric_alarm.dead_letters.metric_name == "ApproximateNumberOfMessagesVisible" &&
      aws_cloudwatch_metric_alarm.dead_letters.dimensions == tomap({ QueueName = "fp-jobs-dlq-dev" }) &&
      aws_cloudwatch_metric_alarm.dead_letters.comparison_operator == "GreaterThanThreshold" &&
      aws_cloudwatch_metric_alarm.dead_letters.threshold == 0 &&
      aws_cloudwatch_metric_alarm.dead_letters.statistic == "Maximum" &&
      aws_cloudwatch_metric_alarm.dead_letters.treat_missing_data == "notBreaching"
    )
    error_message = "C-4: the alarm fires when the dead-letter queue has any message."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.stuck_jobs.metric_name == "ApproximateAgeOfOldestMessage" &&
      aws_cloudwatch_metric_alarm.stuck_jobs.dimensions == tomap({ QueueName = "fp-jobs-dev" }) &&
      aws_cloudwatch_metric_alarm.stuck_jobs.comparison_operator == "GreaterThanThreshold" &&
      aws_cloudwatch_metric_alarm.stuck_jobs.threshold == 900
    )
    error_message = "A job that nobody takes must raise an alarm before it is deleted."
  }

  assert {
    condition = alltrue([
      for alarm in [aws_cloudwatch_metric_alarm.dead_letters, aws_cloudwatch_metric_alarm.stuck_jobs] : alarm.alarm_actions == toset(["arn:aws:sns:eu-west-3:111111111111:fp-alerts"])
    ])
    error_message = "C-4: the alarms must reach the owner by email."
  }

  assert {
    condition     = endswith(aws_cloudwatch_metric_alarm.dead_letters.alarm_name, "-dev") && endswith(aws_cloudwatch_metric_alarm.stuck_jobs.alarm_name, "-dev")
    error_message = "Section 3 row 9: CI may only manage names that end with the environment."
  }
}

run "dashboard" {
  command = plan
  module {
    source = "../../modules/dashboard"
  }
  variables {
    api_id                 = "abc"
    jobs_queue_name        = "fp-jobs-dev"
    dead_letter_queue_name = "fp-jobs-dlq-dev"
    alarm_arns             = ["arn:aws:cloudwatch:eu-west-3:111111111111:alarm:fp-jobs-dlq-not-empty-dev"]
  }

  assert {
    condition = toset(flatten([
      for w in jsondecode(aws_cloudwatch_dashboard.pipeline.dashboard_body).widgets : [for m in w.properties.metrics : join(" ", m)] if w.type == "metric"
      ])) == toset([
      "AWS/ApiGateway Count ApiId abc", "AWS/ApiGateway 4xx ApiId abc", "AWS/ApiGateway 5xx ApiId abc", "AWS/ApiGateway Latency ApiId abc",
      "AWS/SQS ApproximateNumberOfMessagesVisible QueueName fp-jobs-dev", "AWS/SQS ApproximateAgeOfOldestMessage QueueName fp-jobs-dev",
      "AWS/SQS ApproximateNumberOfMessagesVisible QueueName fp-jobs-dlq-dev", "AWS/Lambda Throttles FunctionName fp-worker-dev",
      "AWS/Lambda Invocations FunctionName fp-worker-dev", "AWS/Lambda Errors FunctionName fp-worker-dev", "AWS/Lambda Duration FunctionName fp-worker-dev",
    ])
    error_message = "The dashboard must show the API, the queue and the worker of this environment."
  }

  assert {
    condition     = toset(flatten([for w in jsondecode(aws_cloudwatch_dashboard.pipeline.dashboard_body).widgets : w.properties.alarms if w.type == "alarm"])) == toset(var.alarm_arns)
    error_message = "The dashboard must show the alarms."
  }

  assert {
    condition     = endswith(aws_cloudwatch_dashboard.pipeline.dashboard_name, "-dev")
    error_message = "Section 3 row 9: CI may only manage names that end with the environment."
  }
}

run "whole_environment" {
  command = plan

  assert {
    condition     = output.upload_bucket == "fp-uploads-111111111111-dev"
    error_message = "Section 2: bucket name is fp-uploads-<account>-<env>."
  }
}
