# review-R1 (Critic: Gemini "Neon", verbatim reply)
# Packet: handoff/R1/packet-R1.txt (pasted by the owner, captured 2026-12-23)

ID: R1-01 | Severity: high | File: infra/bootstrap/iam_apply.tf:18-42
Claim: `workload_boundary` allows actions and S3 key prefixes absent from SPEC Section 3 rows 1–6: `sqs:SendMessage` (row 7 is an S3 bucket notification queue policy, not a workload IAM role), `dynamodb:UpdateItem`, `dynamodb:Query`, `sns:Publish`, `xray:PutTraceSegments`, `xray:PutTelemetryRecords` on `*`, and `s3:GetObject`/`s3:PutObject` on `arn:aws:s3:::fp-*-<acct>-*/*` rather than `arn:aws:s3:::fp-uploads-<acct>-*/incoming/*`. Because this policy is the privilege ceiling for all CI-created roles, extra actions expand the blast radius if `fp-gha-apply` is compromised.
Violates: SPEC Section 3 (header rule: "A permission that is not in this table is a finding"; rows 1–6, 10)
Verify: `aws iam simulate-custom-policy --policy-input-list "$(aws iam get-policy-version --policy-arn arn:aws:iam::<acct>:policy/fp-workload-boundary --version-id v1 --query 'PolicyVersion.Document' --output text)" --action-names sqs:SendMessage dynamodb:UpdateItem dynamodb:Query sns:Publish xray:PutTraceSegments s3:GetObject --resource-arns arn:aws:sqs:<region>:<acct>:fp-jobs-dev arn:aws:dynamodb:<region>:<acct>:table/fp-results-dev arn:aws:sns:<region>:<acct>:fp-alerts-dev "*" arn:aws:s3:::fp-uploads-<acct>-dev/other/secret.txt` (all evaluate `allowed`).
Fix: Remove `sqs:SendMessage`, `dynamodb:UpdateItem`, `dynamodb:Query`, `sns:Publish`, and the `XRayTracing` statement from `aws_iam_policy.workload_boundary` (unless SPEC Section 3 is explicitly amended first), and tighten the S3 resource ARN to `"arn:aws:s3:::${local.p}-uploads-${local.acct}-*/incoming/*"`.

ID: R1-02 | Severity: high | File: infra/bootstrap/iam_apply.tf:60-70
Claim: `fp-gha-apply` cannot create the SQS-to-Lambda event source mapping connecting `fp-jobs-<env>` to `fp-worker-<env>` because AWS evaluates `lambda:CreateEventSourceMapping` (and `lambda:ListEventSourceMappings`) against `Resource = "*"` rather than a function or mapping ARN. Because `ProjectServices` restricts `lambda:*` to `function:fp-*` and `event-source-mapping:*`, `terraform apply` will fail with `AccessDeniedException` on resource `*`.
Violates: SPEC Section 3 rows 5 and 9, Constraint C-8
Verify: `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::<acct>:role/fp-gha-apply --action-names lambda:CreateEventSourceMapping lambda:ListEventSourceMappings --resource-arns "*" --context-entries ContextKeyName=lambda:FunctionArn,ContextKeyValues=arn:aws:lambda:<region>:<acct>:function:fp-worker-dev,ContextKeyType=string` (returns `implicitDeny`).
Fix: Add a dedicated statement allowing `lambda:CreateEventSourceMapping` on `resources = ["*"]` with condition `ArnLike` `lambda:FunctionArn = ["arn:aws:lambda:*:${local.acct}:function:${local.p}-*"]`, and add `lambda:ListEventSourceMappings` to `ListOnlyNotResourceScoped`.

ID: R1-03 | Severity: high | File: infra/bootstrap/iam_apply.tf:65
Claim: `ProjectServices` grants `lambda:*` on `arn:aws:lambda:*:${local.acct}:event-source-mapping:*` without a `lambda:FunctionArn` condition. Event source mapping ARNs contain only a UUID (never the `fp-` prefix), allowing `fp-gha-apply` to read, modify, or delete event source mappings belonging to unrelated Lambda functions anywhere in the AWS account.
Violates: SPEC Section 3 row 9 (`fp-*` only)
Verify: `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::<acct>:role/fp-gha-apply --action-names lambda:UpdateEventSourceMapping lambda:DeleteEventSourceMapping --resource-arns arn:aws:lambda:<region>:<acct>:event-source-mapping:00000000-0000-0000-0000-000000000000 --context-entries ContextKeyName=lambda:FunctionArn,ContextKeyValues=arn:aws:lambda:<region>:<acct>:function:other-app-prod,ContextKeyType=string` (returns `allowed`).
Fix: Remove `event-source-mapping:*` from `ProjectServices` and grant only `lambda:GetEventSourceMapping`, `lambda:UpdateEventSourceMapping`, and `lambda:DeleteEventSourceMapping` in a separate statement conditioned on `ArnLike` `lambda:FunctionArn = ["arn:aws:lambda:*:${local.acct}:function:${local.p}-*"]`.

ID: R1-04 | Severity: high | File: infra/bootstrap/iam_apply.tf:123-131
Claim: `ReadAndTidyWorkloadRoles` grants `iam:UpdateAssumeRolePolicy`, `iam:UpdateRole`, `iam:DeleteRole`, `iam:TagRole`, and `iam:UntagRole` on `arn:aws:iam::<acct>:role/fp-*` without an `iam:PermissionsBoundary` condition, even though IAM supports `iam:PermissionsBoundary` on `UpdateAssumeRolePolicy` and `DeleteRole`, and `PassWorkloadRolesToLambdaOnly` (`iam_apply.tf:160-169`) grants `iam:PassRole` on the same root-path `role/fp-*` pattern (`iam:PassRole` does not support `iam:PermissionsBoundary`). Because `ProtectCiRolesAndBoundary` only denylists `plan` and `apply`, any future unbounded `fp-*` role in the account can be taken over via trust-policy rewrite or `PassRole`; furthermore, `UpdateAssumeRolePolicy` lets a compromised CI role point a workload role's trust policy to an external AWS account for persistent out-of-band access.
Violates: SPEC Section 3 rows 9 and 10
Verify: `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::<acct>:role/fp-gha-apply --action-names iam:UpdateAssumeRolePolicy iam:DeleteRole iam:PassRole --resource-arns arn:aws:iam::<acct>:role/fp-other-unbounded --context-entries ContextKeyName=iam:PassedToService,ContextKeyValues=lambda.amazonaws.com,ContextKeyType=string` (returns `allowed` despite missing boundary).
Fix: Put all CI-managed workload roles under a dedicated IAM path (e.g., `arn:aws:iam::${local.acct}:role/${local.p}-workloads/${local.p}-*`) across `ManageWorkloadRolesWithBoundary`, `ReadAndTidyWorkloadRoles`, and `PassWorkloadRolesToLambdaOnly`, and move `iam:UpdateRole`, `iam:UpdateAssumeRolePolicy`, `iam:DeleteRole`, `iam:TagRole`, and `iam:UntagRole` into `ManageWorkloadRolesWithBoundary` so `iam:PermissionsBoundary` is enforced on every mutation.

ID: R1-05 | Severity: high | File: infra/bootstrap/oidc.tf:68-85
Claim: A single `fp-gha-apply` role trusts every environment in `var.environments` (`[for e in var.environments : "${local.repo_sub}:environment:${e}"]`) while holding wildcard write/delete permissions across all `fp-*` resources and all keys in the Terraform state bucket (`iam_apply.tf:48-79`). Once `dev` and `prod` (or `staging`) both appear in `var.environments`, an unapproved `dev` workflow assumes the exact same IAM role and can modify or destroy `prod` resources and overwrite `prod` state.
Violates: SPEC Section 3 row 9 (`environment:<env>` per-environment isolation)
Verify: `terraform plan -var='environments=["dev","prod"]'` and inspect the generated `aws_iam_role.apply.assume_role_policy` alongside `aws_iam_role_policy.apply` (both environments assume the same role with unrestricted cross-env `fp-*` and state-bucket access).
Fix: Provision one apply role per environment using `for_each = toset(var.environments)` (e.g., `fp-gha-apply-<env>`), scoping each role's OIDC `sub` to `:environment:${each.key}`, its resource ARNs to `*-${each.key}`, and its state bucket object permissions to `${each.key}/*`.

ID: R1-06 | Severity: high | File: infra/bootstrap/iam_apply.tf:48-79
Claim: `S3ProjectBuckets`, `ProjectServices`, and `ProjectLogGroups` grant service-level wildcards (`s3:*`, `lambda:*`, `sqs:*`, `dynamodb:*`, `sns:*`, `logs:*`), giving CI full data-plane and execution access well beyond Terraform resource management: reading/deleting customer uploads (`s3:GetObject`/`DeleteObject` on `fp-uploads-*`), reading/mutating DynamoDB items (`dynamodb:Scan`/`Query`/`GetItem`/`PutItem`/`DeleteItem`), invoking Lambdas or creating costly provisioned concurrency (`lambda:InvokeFunction`, `lambda:PutProvisionedConcurrencyConfig`), sending/purging SQS messages, publishing SNS alerts, and reading Lambda logs (`logs:GetLogEvents`/`FilterLogEvents`).
Violates: SPEC Section 3 row 9 (least privilege: create/update/delete of `fp-*` resources, not application data-plane operations)
Verify: `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::<acct>:role/fp-gha-apply --action-names s3:GetObject dynamodb:Scan lambda:InvokeFunction lambda:PutProvisionedConcurrencyConfig logs:FilterLogEvents --resource-arns arn:aws:s3:::fp-uploads-<acct>-prod/incoming/file.pdf arn:aws:dynamodb:<region>:<acct>:table/fp-results-prod arn:aws:lambda:<region>:<acct>:function:fp-worker-prod arn:aws:lambda:<region>:<acct>:function:fp-worker-prod arn:aws:logs:<region>:<acct>:log-group:/aws/lambda/fp-worker-prod:*` (all evaluate `allowed`).
Fix: Replace the service wildcards with explicit Terraform control-plane action allowlists (bucket-configuration S3 actions only without `*Object` on upload buckets; Lambda DDL/code/tag/permission actions without `InvokeFunction` or `PutProvisionedConcurrencyConfig`; DynamoDB table DDL/describe/tag actions only; SQS/SNS queue/topic/policy/subscription DDL only; CloudWatch Logs group/retention/tag actions only).

ID: R1-07 | Severity: medium | File: infra/bootstrap/iam_apply.tf:54-58
Claim: `StateBucket` allows `s3:DeleteObject` across `${aws_s3_bucket.state.arn}/*`, letting `fp-gha-apply` delete `terraform.tfstate` files (inserting delete markers that break Terraform runs until manually restored). Terraform S3 native locking (`use_lockfile = true`) only needs `s3:DeleteObject` on `*.tflock`, as already scoped for `fp-gha-plan` in `oidc.tf:58-62`.
Violates: SPEC Constraint C-6 / Section 3 row 9 (least privilege)
Verify: `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::<acct>:role/fp-gha-apply --action-names s3:DeleteObject --resource-arns arn:aws:s3:::fp-tfstate-<acct>/dev/terraform.tfstate` (returns `allowed`).
Fix: Split `StateBucket` so `s3:GetObject` and `s3:PutObject` target `${aws_s3_bucket.state.arn}/*` while `s3:DeleteObject` targets only `${aws_s3_bucket.state.arn}/*.tflock`.

ID: R1-08 | Severity: medium | File: infra/bootstrap/oidc.tf:9-12
Claim: `local.repo_sub` hardcodes GitHub's immutable subject format (`repo:OWNER@OWNER-ID/REPO@REPO-ID`), which conflicts with SPEC Section 3 rows 8–9 (`repo:<owner>/<repo>:...`). GitHub only emits this format by default for repositories created after 2026-07-15 (or renamed, transferred, or explicitly opted in); against an older repo that has not opted in, every OIDC `sts:AssumeRoleWithWebIdentity` call will fail.
Violates: SPEC Section 3 rows 8 and 9
Verify: In a GitHub Actions workflow on the target repository, decode the live OIDC JWT `sub` claim (`echo "$TOKEN" | cut -d. -f2 | base64 -d | jq -r .sub`) and compare it against `aws iam get-role --role-name fp-gha-plan --query 'Role.AssumeRolePolicyDocument.Statement[0].Condition'`.
Fix: Verify the target repo's emitted OIDC `sub` claim (opt into immutable subject claims in GitHub settings if pre-2026-07-15) and update SPEC Section 3 rows 8–9 to specify the immutable `@<owner_id>`/`@<repo_id>` format so spec and code match.

ID: R1-09 | Severity: medium | File: infra/bootstrap/oidc.tf:15-37
Claim: `fp-gha-plan` trusts `pull_request` and attaches AWS managed `ReadOnlyAccess` with no data-plane denies. Because `ReadOnlyAccess` permits `s3:GetObject` on all SSE-S3 (`AES256`) buckets, `dynamodb:Scan`/`Query`/`GetItem`, `logs:GetLogEvents`, and `lambda:GetFunction`, any contributor opening a PR (and any external fork if a workflow ever misuses `pull_request_target`) can exfiltrate customer uploads from `fp-uploads-*`, read `fp-results-*` records, and read all environment state files, as well as create/delete `*.tflock` objects to block applies.
Violates: none - best practice (security exposure created by SPEC Section 3 row 8's `ReadOnlyAccess` choice)
Verify: `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::<acct>:role/fp-gha-plan --action-names s3:GetObject dynamodb:Scan logs:GetLogEvents --resource-arns arn:aws:s3:::fp-uploads-<acct>-prod/incoming/sample.csv arn:aws:dynamodb:<region>:<acct>:table/fp-results-prod arn:aws:logs:<region>:<acct>:log-group:/aws/lambda/fp-worker-prod:*` (all return `allowed`).
Fix: Add an explicit `Deny` statement on `fp-gha-plan` for application data-plane reads (`s3:GetObject` on `arn:aws:s3:::${local.p}-uploads-${local.acct}-*/*`, `dynamodb:GetItem`/`Scan`/`Query`/`BatchGetItem`, `logs:GetLogEvents`/`FilterLogEvents`) or propose narrowing SPEC row 8 from `ReadOnlyAccess` to a `fp-*` metadata-only policy, and enforce CI policy checks forbidding `pull_request_target`.

ID: R1-10 | Severity: medium | File: infra/bootstrap/state.tf:47-63
Claim: `aws_s3_bucket_lifecycle_configuration.state` expires noncurrent versions after 90 days but omits `expiration { expired_object_delete_marker = true }`. Under `use_lockfile = true` (SPEC C-6), every `plan` and `apply` creates and deletes `<key>.tflock` in this versioned bucket, generating a delete marker on every run; once noncurrent `.tflock` versions expire at 90 days, orphaned expired object delete markers accumulate indefinitely, degrading version-listing latency and bloating bucket metadata.
Violates: SPEC Constraint C-6 (operational edge case with S3 native locking) / none - best practice
Verify: `terraform show -json | jq '.values.root_module.resources[] | select(.address=="aws_s3_bucket_lifecycle_configuration.state") | .values.rule[].expiration'` (outputs empty/null).
Fix: Add a lifecycle rule with `expiration { expired_object_delete_marker = true }` (with empty `filter {}` and no `days`/`date` argument) so S3 automatically cleans up expired delete markers after noncurrent versions expire.

ID: R1-11 | Severity: medium | File: infra/bootstrap/iam_apply.tf:124-129
Claim: `ReadAndTidyWorkloadRoles` omits `iam:ListRoleTags`, which the Terraform AWS provider invokes when reading/refreshing tags on `aws_iam_role` resources, causing `plan`/`apply` failures once workload roles carry tags (including provider `default_tags`). Separately, `DescribeProjectAlarmsAndLogs` (`iam_apply.tf:96-103`) scopes `cloudwatch:DescribeAlarms` to `arn:aws:cloudwatch:*:<acct>:alarm:*`, which works for metric alarms but will fail if composite alarms are ever queried (AWS requires `Resource = "*"` for composite alarms).
Violates: SPEC Constraint C-8 / Section 3 row 9
Verify: `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::<acct>:role/fp-gha-apply --action-names iam:ListRoleTags --resource-arns arn:aws:iam::<acct>:role/fp-worker-dev` (returns `implicitDeny`).
Fix: Add `"iam:ListRoleTags"` to `ReadAndTidyWorkloadRoles` (scoped to the workload role path).

ID: R1-12 | Severity: medium | File: infra/bootstrap/iam_apply.tf:1-176
Claim: There are no automated policy/compliance tests verifying SPEC Section 3 rows 8–10 (permissions boundary requirement on `CreateRole`, deny of boundary removal/replacement, deny of CI role/boundary tampering, `fp-*` isolation, and `CreateEventSourceMapping` reachability), and the Checkov scan (`52 passed, 0 failed`) was explicitly run before the latest edits, leaving current changes unverified.
Violates: SPEC Section 3 rows 8–10 (missing verification) / none - best practice
Verify: `find infra/bootstrap -name '*.tftest.hcl' -o -name '*iam*test*'` (returns no test files) and `checkov -d infra/bootstrap --framework terraform` (re-run against current files).
Fix: Re-run Checkov on the latest files and add an automated `aws iam simulate-principal-policy` (or OPA/Conftest against `terraform show -json` plan output) test suite covering all positive workload-lifecycle actions and negative privilege-escalation/boundary-bypass cases.

ID: R1-13 | Severity: low | File: infra/bootstrap/oidc.tf:2-7
Claim: `aws_iam_openid_connect_provider.github` unconditionally creates the GitHub OIDC provider with a hardcoded legacy SHA-1 thumbprint (`6938fd4d98bab03faadb97b34396831e3780aea1`). AWS permits only one IAM OIDC provider per URL per account, so bootstrap fails with `EntityAlreadyExists` in any account that already uses GitHub Actions OIDC; modern AWS and Terraform AWS provider releases validate GitHub's root CA directly without needing a hardcoded legacy thumbprint.
Violates: none - best practice (edge case / failure mode on shared accounts)
Verify: Run `terraform apply` in an AWS account where `https://token.actions.githubusercontent.com` already exists (fails with `EntityAlreadyExists`).
Fix: Gate creation behind a boolean variable (e.g., `create_github_oidc_provider`, falling back to `data "aws_iam_openid_connect_provider"`), and drop `thumbprint_list` if targeting AWS provider v5.54+ (or fetch dynamically with `data.tls_certificate` if an older provider version is pinned).

ID: R1-14 | Severity: low | File: infra/bootstrap/budget.tf:1-27
Claim: `aws_budgets_budget.monthly` alerts only at 50% actual, 100% actual, and 100% forecasted via email, with no intermediate 80% warning before the cap is breached despite AWS Budgets' 8–12 hour billing update lag, and applies account-wide with no `cost_filter` (noisy in shared accounts). Note on the line 1 pricing comment: notification-only budgets are permanently free ($0/month; first 2 action-enabled budgets are also free, $0.10/day thereafter).
Violates: none - best practice (cost guardrail responsiveness)
Verify: `terraform show -json | jq '.values.root_module.resources[] | select(.address=="aws_budgets_budget.monthly") | .values.notification[].threshold'` (returns only `50`, `100`, `100`).
Fix: Add an 80% `ACTUAL` notification (and optionally an 80% `FORECASTED` notification), add a `cost_filter` if the account is shared across projects, and update the line 1 comment to record the verified $0/month pricing for notification-only budgets.

Open Questions
None were submitted in this round (`=== OPEN QUESTIONS ===` is `None.`).

Scanner Findings & Suppressions

* Do not suppress anything yet — Checkov output is stale. The report (`52 passed, 0 failed`) predates the latest edits and lists zero finding IDs. Re-run Checkov on the current commit before approving any suppressions.
* Likely legitimate suppressions (if triggered on re-run, with documented rationale):
   * `CKV_AWS_144` (S3 cross-region replication on `aws_s3_bucket.state`): suppress for a cost-constrained small project where single-region versioned S3 satisfies SPEC C-6.
   * `CKV_AWS_145` (S3 KMS CMK encryption on `aws_s3_bucket.state`): suppress because SPEC C-6 requires encryption without mandating a CMK, and `AES256` avoids $1/month KMS key charges.
   * `CKV_AWS_18` (S3 access logging on `aws_s3_bucket.state`): acceptable to suppress only if account-level CloudTrail or cost constraints justify omitting a separate logging bucket.
* Do NOT suppress (if triggered on re-run): `CKV_AWS_107`, `CKV_AWS_108`, `CKV_AWS_109`, `CKV_AWS_110`, `CKV_AWS_111`, `CKV_AWS_355`, `CKV_AWS_356` on `iam_apply.tf` or `CKV_AWS_274` on `oidc.tf` — those map directly to real least-privilege findings (`R1-01`, `R1-03`, `R1-04`, `R1-06`, `R1-09`) and must be fixed rather than suppressed.

---
## Author response (Claude) — one line per finding

IAM claims were checked against the AWS Service Authorization Reference (servicereference.us-east-1.amazonaws.com).
Tests: `infra/bootstrap/tests/iam.tftest.hcl` (runs: trust, boundary, apply_role). Checkov re-run on the fixed code: 62 passed, 0 failed.

| ID | Action | Evidence |
|----|--------|----------|
| R1-01 | fixed | Boundary now holds exactly the actions of rows 1-6; test `boundary`. X-Ray must get a SPEC row before M4 |
| R1-02 | fixed | AWS lists no resource type for CreateEventSourceMapping, so `*` + `lambda:FunctionArn` condition; test `apply_role` |
| R1-03 | fixed, one limit | Get/Update/Delete carry the condition. Tag actions cannot (AWS has no FunctionArn key for them), so tags stay open |
| R1-04 | fixed, one rebuttal | Path `/fp-workloads/` + boundary condition; test `apply_role`. Rebutted for TagRole/UntagRole: AWS has no PermissionsBoundary key for them, so the proposed fix would always deny and break Terraform tagging. Residual risk accepted: CI can still edit a workload role's trust policy, capped by the boundary |
| R1-05 | fixed | One role per environment, own resources and own state prefix `envs/<env>/`; tests `trust`, `apply_role` |
| R1-06 | fixed | Explicit action lists; bucket ARN only, so no file access; test `apply_role`. Consequence: destroying a non-empty bucket needs a decision at M1 (AC-9) |
| R1-07 | fixed | DeleteObject only on `*.tflock`; test `apply_role` |
| R1-08 | code kept, SPEC change proposed | The repo does not exist yet, so it will use the new format. See handoff/R1/spec-changes.md. Live `sub` to be checked on the first PR |
| R1-09 | fixed | Deny on uploads, table items, messages and log lines for the plan role. Fork PRs get no OIDC token; `pull_request_target` is not used |
| R1-10 | fixed | `expired_object_delete_marker = true` in state.tf |
| R1-11 | fixed / rebutted | ListRoleTags added. Composite alarms are not in the SPEC. Also found: DescribeLogGroups has no resource type, moved to `*` |
| R1-12 | fixed offline, rest deferred to M0 apply | Offline tests added to `make validate` and CI. `simulate-principal-policy` needs a real account: run once after bootstrap (AC-2) |
| R1-13 | fixed / rebutted | Thumbprint removed. No on/off variable: the account is new and dedicated |
| R1-14 | fixed / rebutted | 80 % alert added. No cost filter: a dedicated account should alert on everything |

## Owner decision
| ID | Decision | Note |
|----|----------|------|
| R1-04 residual risk | accepted | 2026-12-23, capped by the boundary |
| R1-08 + SPEC changes | accepted | 2026-12-23, SPEC section 3 rows 8-10 and Q-1 updated |
