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
    condition     = one(aws_s3_bucket_lifecycle_configuration.uploads.rule[0].expiration).days == 7
    error_message = "C-7: uploads expire after 7 days."
  }
}

run "api" {
  command = plan
  module {
    source = "../../modules/api"
  }
  variables {
    account_id               = "111111111111"
    source_dir               = "../../../app/src"
    upload_bucket            = "fp-uploads-111111111111-dev"
    permissions_boundary_arn = "arn:aws:iam::111111111111:policy/fp-workload-boundary"
  }

  assert {
    condition     = toset(flatten([for s in jsondecode(aws_iam_role_policy.api.policy).Statement : s.Action])) == toset(["s3:PutObject", "logs:CreateLogStream", "logs:PutLogEvents"])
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
    condition     = one(aws_apigatewayv2_stage.default.default_route_settings).throttling_rate_limit <= 5
    error_message = "The public API must stay throttled."
  }
}

run "whole_environment" {
  command = plan

  assert {
    condition     = output.upload_bucket == "fp-uploads-111111111111-dev"
    error_message = "Section 2: bucket name is fp-uploads-<account>-<env>."
  }
}
