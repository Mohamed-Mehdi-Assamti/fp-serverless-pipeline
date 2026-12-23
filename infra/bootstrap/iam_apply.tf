# Permissions for the CI apply role, scoped to fp-* resources (SPEC section 3 rows 9-10).
# Start narrow; widen only through a SPEC change + Critic review.
# API Gateway permissions are deliberately absent until SPEC Q-2 is decided.

locals {
  p    = var.project
  acct = local.account_id
}

# ---------- permissions boundary every workload role must carry ----------
resource "aws_iam_policy" "workload_boundary" {
  name        = "${local.p}-workload-boundary"
  description = "Ceiling for any role the apply role creates. Prevents privilege escalation."
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "WorkloadDataPlane"
        Effect = "Allow"
        Action = [
          "s3:GetObject", "s3:PutObject",
          "sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes",
          "sqs:ChangeMessageVisibility", "sqs:SendMessage",
          "dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:UpdateItem", "dynamodb:Query",
          "logs:CreateLogStream", "logs:PutLogEvents",
          "sns:Publish"
        ]
        Resource = [
          "arn:aws:s3:::${local.p}-*/*",
          "arn:aws:sqs:*:${local.acct}:${local.p}-*",
          "arn:aws:dynamodb:*:${local.acct}:table/${local.p}-*",
          "arn:aws:logs:*:${local.acct}:log-group:/aws/lambda/${local.p}-*:*",
          "arn:aws:sns:*:${local.acct}:${local.p}-*"
        ]
      },
      {
        Sid      = "XRayTracing"
        Effect   = "Allow"
        Action   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
        Resource = "*"
      }
    ]
  })
}

data "aws_iam_policy_document" "apply" {
  statement {
    sid       = "S3ProjectBuckets"
    actions   = ["s3:*"]
    resources = ["arn:aws:s3:::${local.p}-*-${local.acct}-*", "arn:aws:s3:::${local.p}-*-${local.acct}-*/*"]
  }

  statement {
    sid       = "StateBucket"
    actions   = ["s3:ListBucket", "s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
  }

  statement {
    sid     = "ProjectServices"
    actions = ["lambda:*", "sqs:*", "dynamodb:*", "sns:*"]
    resources = [
      "arn:aws:lambda:*:${local.acct}:function:${local.p}-*",
      "arn:aws:lambda:*:${local.acct}:event-source-mapping:*",
      "arn:aws:sqs:*:${local.acct}:${local.p}-*",
      "arn:aws:dynamodb:*:${local.acct}:table/${local.p}-*",
      "arn:aws:sns:*:${local.acct}:${local.p}-*"
    ]
  }

  statement {
    sid     = "ProjectLogGroups"
    actions = ["logs:*"]
    resources = [
      "arn:aws:logs:*:${local.acct}:log-group:/aws/lambda/${local.p}-*",
      "arn:aws:logs:*:${local.acct}:log-group:/aws/lambda/${local.p}-*:*"
    ]
  }

  statement {
    sid       = "ProjectAlarms"
    actions   = ["cloudwatch:PutMetricAlarm", "cloudwatch:DeleteAlarms", "cloudwatch:TagResource", "cloudwatch:UntagResource", "cloudwatch:ListTagsForResource"]
    resources = ["arn:aws:cloudwatch:*:${local.acct}:alarm:${local.p}-*"]
  }

  statement {
    sid = "ListOnlyNotResourceScoped"
    actions = [
      "lambda:GetAccountSettings", "lambda:ListFunctions",
      "sqs:ListQueues", "dynamodb:ListTables", "sns:ListTopics", "iam:ListPolicies"
    ]
    resources = ["*"]
  }

  statement {
    sid     = "DescribeProjectAlarmsAndLogs"
    actions = ["cloudwatch:DescribeAlarms", "logs:DescribeLogGroups"]
    resources = [
      "arn:aws:cloudwatch:*:${local.acct}:alarm:*",
      "arn:aws:logs:*:${local.acct}:log-group:*"
    ]
  }

  statement {
    sid       = "ReadBoundaryPolicy"
    actions   = ["iam:GetPolicy", "iam:GetPolicyVersion"]
    resources = [aws_iam_policy.workload_boundary.arn]
  }

  # Roles may be created/changed only if they carry the workload boundary.
  statement {
    sid       = "ManageWorkloadRolesWithBoundary"
    actions   = ["iam:CreateRole", "iam:PutRolePolicy", "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:DeleteRolePolicy"]
    resources = ["arn:aws:iam::${local.acct}:role/${local.p}-*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.workload_boundary.arn]
    }
  }

  statement {
    sid = "ReadAndTidyWorkloadRoles"
    actions = [
      "iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole", "iam:TagRole", "iam:UntagRole",
      "iam:UpdateRole", "iam:UpdateAssumeRolePolicy", "iam:DeleteRole"
    ]
    resources = ["arn:aws:iam::${local.acct}:role/${local.p}-*"]
  }

  # Never let CI touch its own roles or the boundary.
  statement {
    sid       = "ProtectCiRolesAndBoundary"
    effect    = "Deny"
    actions   = ["iam:*"]
    resources = [aws_iam_role.plan.arn, aws_iam_role.apply.arn, aws_iam_policy.workload_boundary.arn]
  }

  statement {
    sid       = "DenyBoundaryRemoval"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary"]
    resources = ["*"]
  }

  statement {
    sid       = "DenyOtherBoundaries"
    effect    = "Deny"
    actions   = ["iam:PutRolePermissionsBoundary"]
    resources = ["*"]
    condition {
      test     = "StringNotEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.workload_boundary.arn]
    }
  }

  statement {
    sid       = "PassWorkloadRolesToLambdaOnly"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.acct}:role/${local.p}-*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "apply" {
  name   = "fp-apply-scoped"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.apply.json
}
