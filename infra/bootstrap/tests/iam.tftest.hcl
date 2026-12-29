# Security rules of SPEC section 3, checked on the generated policies.
# Runs offline: fake credentials, plan only, no AWS account needed. Needs Terraform >= 1.11.
#   terraform -chdir=infra/bootstrap test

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

override_resource {
  target          = aws_iam_openid_connect_provider.github
  override_during = plan
  values          = { arn = "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com" }
}

variables {
  github_owner    = "owner"
  github_owner_id = "11"
  github_repo     = "repo"
  github_repo_id  = "22"
  budget_email    = "test@example.com"
  environments    = ["dev", "prod"]
}

override_resource {
  target          = aws_sns_topic.alerts
  override_during = plan
  values          = { arn = "arn:aws:sns:eu-west-3:111111111111:fp-alerts" }
}

run "alerts" {
  command = plan

  assert {
    condition = {
      for s in jsondecode(aws_sns_topic_policy.alerts.policy).Statement : s.Sid => [s.Effect, s.Principal, s.Action, s.Condition]
      } == {
      OnlyOurAlarms = ["Allow", { Service = "cloudwatch.amazonaws.com" }, "sns:Publish", {
        ArnLike      = { "aws:SourceArn" = "arn:aws:cloudwatch:eu-west-3:111111111111:alarm:fp-*" }
        StringEquals = { "aws:SourceAccount" = "111111111111" }
      }]
      DenyInsecureTransport = ["Deny", "*", "sns:Publish", { Bool = { "aws:SecureTransport" = "false" } }]
    }
    error_message = "C-4: only our own alarms may send mails."
  }

  assert {
    condition     = aws_sns_topic_subscription.owner.protocol == "email" && aws_sns_topic_subscription.owner.endpoint == var.budget_email
    error_message = "C-4: alarms must reach the owner by email."
  }
}

run "trust" {
  command = plan

  assert {
    condition     = jsondecode(aws_iam_role.plan.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:owner@11/repo@22:pull_request"
    error_message = "Row 8: the plan role must trust only pull requests of this repo."
  }

  assert {
    condition = alltrue([
      for env, role in aws_iam_role.apply :
      jsondecode(role.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:owner@11/repo@22:environment:${env}"
    ])
    error_message = "Row 9: each apply role must trust only its own GitHub environment."
  }
}

run "boundary" {
  command = plan

  assert {
    condition = toset(flatten([for s in jsondecode(aws_iam_policy.workload_boundary.policy).Statement : s.Action])) == toset([
      "s3:GetObject", "s3:PutObject",
      "sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes", "sqs:ChangeMessageVisibility",
      "dynamodb:GetItem", "dynamodb:PutItem",
      "logs:CreateLogStream", "logs:PutLogEvents",
      "xray:PutTraceSegments", "xray:PutTelemetryRecords"
    ])
    error_message = "Rows 1-6 and 11: the boundary must hold exactly the actions listed in SPEC section 3."
  }

  assert {
    condition = !strcontains(aws_iam_policy.workload_boundary.policy, "tfstate") && [
      for s in jsondecode(aws_iam_policy.workload_boundary.policy).Statement : [s.Sid, s.Condition.StringEquals["aws:RequestedRegion"]] if s.Resource == "*"
    ] == [["Traces", "eu-west-3"]]
    error_message = "The boundary must not reach the state bucket. Only traces may use a bare * resource, and only in our region."
  }
}

run "apply_role" {
  command = plan

  assert {
    condition = alltrue(flatten([
      for doc in data.aws_iam_policy_document.apply : [
        for s in jsondecode(doc.json).Statement : [
          for a in flatten([try(s.Action, [])]) : !endswith(a, ":*")
        ] if s.Effect == "Allow"
      ]
    ]))
    error_message = "Row 9: no service-wide wildcard such as s3:* in an Allow."
  }

  assert {
    condition = length(setintersection(
      toset(flatten([for s in jsondecode(data.aws_iam_policy_document.apply["dev"].json).Statement : try(s.Action, []) if s.Effect == "Allow"])),
      toset([
        "dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:DeleteItem", "dynamodb:Query", "dynamodb:Scan",
        "lambda:InvokeFunction", "lambda:PutProvisionedConcurrencyConfig",
        "sqs:SendMessage", "sqs:ReceiveMessage", "sqs:PurgeQueue", "sns:Publish",
        "logs:GetLogEvents", "logs:FilterLogEvents"
      ])
    )) == 0
    error_message = "Row 9: CI manages resources, it must not read or change app data."
  }

  assert {
    condition     = !strcontains(data.aws_iam_policy_document.apply["dev"].json, "prod") && !strcontains(data.aws_iam_policy_document.apply["prod"].json, "-dev")
    error_message = "Row 9: one environment must not reach the other."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(data.aws_iam_policy_document.apply["dev"].json).Statement : [
        for a in flatten([try(s.Action, [])]) :
        try(s.Condition.StringEquals["iam:PermissionsBoundary"], "") == "arn:aws:iam::111111111111:policy/fp-workload-boundary"
        if contains(["iam:CreateRole", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy", "iam:DeleteRole", "iam:PutRolePolicy", "iam:AttachRolePolicy"], a)
      ] if s.Effect == "Allow"
    ]))
    error_message = "Row 10: every role change must require the workload boundary."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(data.aws_iam_policy_document.apply["dev"].json).Statement :
      endswith(s.Resource, ".tflock") if s.Effect == "Allow" && contains(flatten([try(s.Action, [])]), "s3:DeleteObject")
    ])
    error_message = "C-6: CI may delete lock files, never the state itself."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(data.aws_iam_policy_document.apply["dev"].json).Statement :
      can(s.Condition.ArnLike["lambda:FunctionArn"]) if contains(flatten([try(s.Action, [])]), "lambda:CreateEventSourceMapping")
    ])
    error_message = "Row 9: event source mappings only for our own functions."
  }

  assert {
    condition = {
      for s in jsondecode(data.aws_iam_policy_document.apply["dev"].json).Statement : s.Sid => s.Condition
      if contains(["CreateHttpApis", "ChangeOwnHttpApis"], s.Sid)
      } == {
      CreateHttpApis    = { StringLike = { "apigateway:Request/ApiName" = "fp-*-dev" } }
      ChangeOwnHttpApis = { StringLike = { "apigateway:Resource/ApiName" = "fp-*-dev" } }
    }
    error_message = "Row 9: CI may create, change or delete only APIs named fp-*-<env>."
  }

  # Everything else that writes to API Gateway must be one of the path-limited exceptions in row 9.
  assert {
    condition = toset([
      for s in jsondecode(data.aws_iam_policy_document.apply["dev"].json).Statement : s.Sid
      if s.Effect == "Allow" && anytrue([for a in flatten([try(s.Action, [])]) : startswith(a, "apigateway:") && a != "apigateway:GET"])
    ]) == toset(["CreateHttpApis", "ChangeOwnHttpApis", "HttpApiParts", "TagHttpApis", "TagHttpApiStages"])
    error_message = "Row 9: unexpected API Gateway write permission."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(data.aws_iam_policy_document.apply["dev"].json).Statement : [
        for r in flatten([s.Resource]) : startswith(r, "arn:aws:apigateway:eu-west-3::/") && r != "arn:aws:apigateway:eu-west-3::/*"
      ] if anytrue([for a in flatten([try(s.Action, [])]) : startswith(a, "apigateway:")])
    ]))
    error_message = "Row 9: API Gateway permissions stay in our region and never cover everything."
  }

  assert {
    condition = length([
      for s in jsondecode(data.aws_iam_policy_document.apply["dev"].json).Statement : s
      if s.Effect == "Deny" && s.Sid == "ProtectCiRolesAndBoundary" && contains(s.Resource, "arn:aws:iam::111111111111:role/fp-gha-*") && contains(s.Resource, "arn:aws:iam::111111111111:policy/fp-workload-boundary")
    ]) == 1
    error_message = "CI must be denied changes to its own roles and the boundary."
  }

  assert {
    condition = [
      for s in jsondecode(data.aws_iam_policy_document.apply["dev"].json).Statement : s.Resource
      if contains(flatten([try(s.Action, [])]), "execute-api:Invoke")
    ] == ["arn:aws:execute-api:eu-west-3:111111111111:*/$default/POST/uploads"]
    error_message = "Row 9: CI may ask for an upload link, but never read a result."
  }

  # IAM limit for inline policies on one role: 10,240 characters, spaces not counted.
  assert {
    condition     = length(replace(data.aws_iam_policy_document.apply["prod"].json, "/\\s/", "")) < 10240
    error_message = "Inline policy is over the IAM size limit."
  }
}
