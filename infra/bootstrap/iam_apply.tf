# Permissions for the CI apply roles, one per environment (SPEC section 3 rows 9-10).
# Rules: list actions one by one (no "service:*"), manage resources but never read app data,
# and only touch resources named fp-*-<env>. Widen only through a SPEC change + Critic review.

locals {
  p    = var.project
  acct = local.account_id

  # CI-managed roles live under their own IAM path, so no other role in the account can match.
  workload_role_path = "/${local.p}-workloads/"

  # Built from names, not resource attributes, so "terraform plan" shows the full policies before anything exists.
  state_bucket_arn = "arn:aws:s3:::${local.state_bucket}"
  boundary_arn     = "arn:aws:iam::${local.acct}:policy/${local.p}-workload-boundary"
}

# ---------- permissions boundary every workload role must carry ----------
# Exactly the actions of SPEC section 3 rows 1-6 and 11.
resource "aws_iam_policy" "workload_boundary" {
  name        = "${local.p}-workload-boundary"
  description = "Ceiling for any role the apply role creates. Prevents privilege escalation."
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "Uploads"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "arn:aws:s3:::${local.p}-uploads-${local.acct}-*/incoming/*"
      },
      {
        Sid      = "Jobs"
        Effect   = "Allow"
        Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes", "sqs:ChangeMessageVisibility"]
        Resource = "arn:aws:sqs:*:${local.acct}:${local.p}-jobs-*"
      },
      {
        Sid      = "Results"
        Effect   = "Allow"
        Action   = ["dynamodb:GetItem", "dynamodb:PutItem"]
        Resource = "arn:aws:dynamodb:*:${local.acct}:table/${local.p}-results-*"
      },
      {
        Sid      = "Logs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:*:${local.acct}:log-group:/aws/lambda/${local.p}-*:*"
      },
      {
        Sid       = "Traces"
        Effect    = "Allow"
        Action    = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
        Resource  = "*" # IAM knows no resource for these actions
        Condition = { StringEquals = { "aws:RequestedRegion" = var.region } }
      }
    ]
  })
}

data "aws_iam_policy_document" "apply" {
  for_each = toset(var.environments)

  # Bucket ARN only, no "/*": CI configures buckets but cannot touch the files inside.
  statement {
    sid = "S3BucketSettings"
    actions = [
      "s3:CreateBucket", "s3:DeleteBucket", "s3:DeleteBucketPolicy", "s3:ListBucket",
      "s3:GetBucket*", "s3:PutBucket*",
      "s3:GetAccelerateConfiguration", "s3:GetReplicationConfiguration",
      "s3:GetEncryptionConfiguration", "s3:PutEncryptionConfiguration",
      "s3:GetLifecycleConfiguration", "s3:PutLifecycleConfiguration",
      "s3:TagResource", "s3:UntagResource", "s3:ListTagsForResource"
    ]
    resources = ["arn:aws:s3:::${local.p}-*-${local.acct}-${each.key}"]
  }

  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [local.state_bucket_arn]
  }

  statement {
    sid       = "ReadWriteOwnState"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${local.state_bucket_arn}/envs/${each.key}/*"]
  }

  statement {
    sid       = "ReleaseOwnStateLock"
    actions   = ["s3:DeleteObject"]
    resources = ["${local.state_bucket_arn}/envs/${each.key}/*.tflock"]
  }

  statement {
    sid = "LambdaFunctions"
    actions = [
      "lambda:CreateFunction", "lambda:DeleteFunction",
      "lambda:UpdateFunctionCode", "lambda:UpdateFunctionConfiguration",
      "lambda:GetFunction", "lambda:GetFunctionConfiguration", "lambda:GetFunctionCodeSigningConfig",
      "lambda:ListVersionsByFunction", "lambda:PublishVersion",
      "lambda:GetFunctionConcurrency", "lambda:PutFunctionConcurrency", "lambda:DeleteFunctionConcurrency",
      "lambda:GetPolicy", "lambda:AddPermission", "lambda:RemovePermission",
      "lambda:TagResource", "lambda:UntagResource", "lambda:ListTags"
    ]
    resources = ["arn:aws:lambda:*:${local.acct}:function:${local.p}-*-${each.key}"]
  }

  # Mapping ARNs hold only a random id, so the function name is checked by condition instead.
  # CreateEventSourceMapping has no resource type at all in IAM, hence "*".
  statement {
    sid = "LambdaEventSourceMappings"
    actions = [
      "lambda:CreateEventSourceMapping", "lambda:GetEventSourceMapping",
      "lambda:UpdateEventSourceMapping", "lambda:DeleteEventSourceMapping"
    ]
    resources = ["*"]
    condition {
      test     = "ArnLike"
      variable = "lambda:FunctionArn"
      values   = ["arn:aws:lambda:*:${local.acct}:function:${local.p}-*-${each.key}"]
    }
  }

  # IAM offers no lambda:FunctionArn condition on tag actions. Tags only, no behaviour change possible.
  statement {
    sid       = "LambdaEventSourceMappingTags"
    actions   = ["lambda:TagResource", "lambda:UntagResource", "lambda:ListTags"]
    resources = ["arn:aws:lambda:*:${local.acct}:event-source-mapping:*"]
  }

  # API ids are random, so the API itself is matched by name. IAM has no name condition for the parts
  # inside an API (routes, integrations, stages) or for tags: those are limited by region and path only
  # (exception recorded in SPEC section 3 row 9).
  statement {
    sid       = "CreateHttpApis"
    actions   = ["apigateway:POST"]
    resources = ["arn:aws:apigateway:${var.region}::/apis"]
    condition {
      test     = "StringLike"
      variable = "apigateway:Request/ApiName"
      values   = ["${local.p}-*-${each.key}"]
    }
  }

  statement {
    sid       = "ChangeOwnHttpApis"
    actions   = ["apigateway:PATCH", "apigateway:DELETE"]
    resources = ["arn:aws:apigateway:${var.region}::/apis/*"]
    condition {
      test     = "StringLike"
      variable = "apigateway:Resource/ApiName"
      values   = ["${local.p}-*-${each.key}"]
    }
  }

  statement {
    sid     = "HttpApiParts"
    actions = ["apigateway:POST", "apigateway:PUT", "apigateway:PATCH", "apigateway:DELETE"]
    resources = [
      for part in ["routes", "integrations", "stages"] : "arn:aws:apigateway:${var.region}::/apis/*/${part}*"
    ]
  }

  statement {
    sid       = "ReadHttpApis"
    actions   = ["apigateway:GET"]
    resources = ["arn:aws:apigateway:${var.region}::/apis", "arn:aws:apigateway:${var.region}::/apis/*", "arn:aws:apigateway:${var.region}::/tags/*"]
  }

  statement {
    sid       = "TagHttpApis"
    actions   = ["apigateway:POST", "apigateway:PUT", "apigateway:PATCH", "apigateway:DELETE"]
    resources = ["arn:aws:apigateway:${var.region}::/tags/*"]
  }

  # AWS checks these two when a stage is created with tags, but does not list them in its IAM reference
  # (first deploy, 2026-12-29: AccessDenied on apigateway:TagResource). A policy linter may call them unknown.
  statement {
    sid       = "TagHttpApiStages"
    actions   = ["apigateway:TagResource", "apigateway:UntagResource"]
    resources = ["arn:aws:apigateway:${var.region}::/apis/*/stages*"]
  }

  # The smoke test after a deploy calls our one route. It returns an upload link, never stored data.
  statement {
    sid       = "SmokeTestUploadRoute"
    actions   = ["execute-api:Invoke"]
    resources = ["arn:aws:execute-api:${var.region}:${local.acct}:*/$default/POST/uploads"]
  }

  statement {
    sid = "SqsQueues"
    actions = [
      "sqs:CreateQueue", "sqs:DeleteQueue", "sqs:GetQueueUrl",
      "sqs:GetQueueAttributes", "sqs:SetQueueAttributes",
      "sqs:ListQueueTags", "sqs:TagQueue", "sqs:UntagQueue"
    ]
    resources = ["arn:aws:sqs:*:${local.acct}:${local.p}-*-${each.key}"]
  }

  statement {
    sid = "DynamodbTables"
    actions = [
      "dynamodb:CreateTable", "dynamodb:DeleteTable", "dynamodb:DescribeTable", "dynamodb:UpdateTable",
      "dynamodb:DescribeContinuousBackups", "dynamodb:UpdateContinuousBackups",
      "dynamodb:DescribeTimeToLive", "dynamodb:UpdateTimeToLive",
      "dynamodb:ListTagsOfResource", "dynamodb:TagResource", "dynamodb:UntagResource"
    ]
    resources = ["arn:aws:dynamodb:*:${local.acct}:table/${local.p}-*-${each.key}"]
  }

  statement {
    sid = "LogGroups"
    actions = [
      "logs:CreateLogGroup", "logs:DeleteLogGroup",
      "logs:PutRetentionPolicy", "logs:DeleteRetentionPolicy",
      "logs:ListTagsForResource", "logs:TagResource", "logs:UntagResource"
    ]
    resources = [
      "arn:aws:logs:*:${local.acct}:log-group:/aws/lambda/${local.p}-*-${each.key}",
      "arn:aws:logs:*:${local.acct}:log-group:/aws/lambda/${local.p}-*-${each.key}:*"
    ]
  }

  statement {
    sid       = "Alarms"
    actions   = ["cloudwatch:PutMetricAlarm", "cloudwatch:DeleteAlarms", "cloudwatch:TagResource", "cloudwatch:UntagResource", "cloudwatch:ListTagsForResource"]
    resources = ["arn:aws:cloudwatch:*:${local.acct}:alarm:${local.p}-*-${each.key}"]
  }

  statement {
    sid       = "DescribeAlarms"
    actions   = ["cloudwatch:DescribeAlarms"]
    resources = ["arn:aws:cloudwatch:*:${local.acct}:alarm:*"]
  }

  statement {
    sid       = "Dashboards"
    actions   = ["cloudwatch:PutDashboard", "cloudwatch:GetDashboard", "cloudwatch:DeleteDashboards"]
    resources = ["arn:aws:cloudwatch::${local.acct}:dashboard/${local.p}-*-${each.key}"]
  }

  statement {
    sid = "ListOnlyNotResourceScoped"
    actions = [
      "lambda:GetAccountSettings", "lambda:ListFunctions", "lambda:ListEventSourceMappings",
      "sqs:ListQueues", "dynamodb:ListTables", "iam:ListPolicies", "logs:DescribeLogGroups"
    ]
    resources = ["*"]
  }

  statement {
    sid       = "ReadBoundaryPolicy"
    actions   = ["iam:GetPolicy", "iam:GetPolicyVersion"]
    resources = [local.boundary_arn]
  }

  # Roles may be created, changed or deleted only if they carry the workload boundary.
  statement {
    sid = "ManageWorkloadRolesWithBoundary"
    actions = [
      "iam:CreateRole", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy", "iam:DeleteRole",
      "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:AttachRolePolicy", "iam:DetachRolePolicy"
    ]
    resources = ["arn:aws:iam::${local.acct}:role${local.workload_role_path}${local.p}-*-${each.key}"]
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [local.boundary_arn]
    }
  }

  # IAM has no boundary condition for tag actions, so they sit here with the reads.
  statement {
    sid = "ReadAndTagWorkloadRoles"
    actions = [
      "iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole", "iam:ListRoleTags", "iam:TagRole", "iam:UntagRole"
    ]
    resources = ["arn:aws:iam::${local.acct}:role${local.workload_role_path}${local.p}-*-${each.key}"]
  }

  statement {
    sid       = "PassWorkloadRolesToLambdaOnly"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.acct}:role${local.workload_role_path}${local.p}-*-${each.key}"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com"]
    }
  }

  # Never let CI change its own roles or the boundary. Reads stay possible, so ReadBoundaryPolicy works.
  statement {
    sid         = "ProtectCiRolesAndBoundary"
    effect      = "Deny"
    not_actions = ["iam:Get*", "iam:List*"]
    resources   = ["arn:aws:iam::${local.acct}:role/${local.p}-gha-*", local.boundary_arn]
  }

  statement {
    sid       = "DenyBoundaryChanges"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary", "iam:PutRolePermissionsBoundary"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "apply" {
  for_each = aws_iam_role.apply

  name   = "${local.p}-apply-scoped"
  role   = each.value.id
  policy = data.aws_iam_policy_document.apply[each.key].json
}
