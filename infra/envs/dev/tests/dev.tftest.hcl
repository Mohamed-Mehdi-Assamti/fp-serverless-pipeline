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
    permissions_boundary_arn = "arn:aws:iam::111111111111:policy/fp-workload-boundary"
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.api.policy).Statement == [
      { Sid = "PresignUploads", Effect = "Allow", Action = "s3:PutObject", Resource = "arn:aws:s3:::fp-uploads-111111111111-dev/incoming/*" },
      { Sid = "WriteOwnLogs", Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "arn:aws:logs:eu-west-3:111111111111:log-group:/aws/lambda/fp-api-dev:*" },
    ]
    error_message = "Section 3 rows 1 and 4: fp-api may only presign uploads and write its logs."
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
    condition     = aws_apigatewayv2_route.create_upload.authorization_type == "AWS_IAM"
    error_message = "Only signed callers may get an upload link."
  }

  assert {
    condition     = length(aws_lambda_function.api.vpc_config) == 0
    error_message = "C-1: Lambda stays outside a VPC."
  }

  assert {
    condition     = aws_lambda_permission.api_gateway.source_arn == "arn:aws:execute-api:eu-west-3:111111111111:abc/*/POST/uploads"
    error_message = "Only our route may call the function."
  }
}

run "whole_environment" {
  command = plan

  assert {
    condition     = output.upload_bucket == "fp-uploads-111111111111-dev"
    error_message = "Section 2: bucket name is fp-uploads-<account>-<env>."
  }
}
