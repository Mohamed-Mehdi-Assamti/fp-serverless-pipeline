# review-R0 (Critic: Gemini, verbatim reply)
# Source chat: https://gemini.google.com/app/57888eccc5920d27  (captured 2026-12-19)

ID: R0-01 | Severity: critical | File: infra/modules/worker/main.tf:28-32
Claim: The IAM policy grants dynamodb:* on *, giving the worker role unrestricted DynamoDB permissions across all tables in the account/region instead of limiting it to dynamodb:PutItem and dynamodb:GetItem on the fp-results-dev table ARN.
Violates: SPEC §3 row 3; AC-2 (also triggers Checkov CKV_AWS_289, CKV_AWS_290, CKV_AWS_355)
Verify: aws accessanalyzer validate-policy --policy-type IDENTITY_POLICY --policy-document file://worker-policy.json (fails with wildcard action/resource findings)
Fix: Restrict Action to ["dynamodb:PutItem", "dynamodb:GetItem"] and Resource to the exact fp-results-dev table ARN (e.g., aws_dynamodb_table.results.arn or a parameterized ARN variable var.results_table_arn if the table is managed in another module).

ID: R0-02 | Severity: high | File: infra/modules/worker/main.tf:33-37
Claim: The CloudWatch Logs statement sets Resource = "*" instead of scoping permissions to the /aws/lambda/fp-worker-dev log group ARN (and its log streams).
Violates: SPEC §3 row 4; AC-2 (also triggers Checkov CKV_AWS_355)
Verify: aws accessanalyzer validate-policy --policy-type IDENTITY_POLICY --policy-document file://worker-policy.json (flags wildcard resource on restrictable log actions)
Fix: Set Resource = ["${aws_cloudwatch_log_group.worker.arn}:*"] (or include both the log group ARN and :* depending on exact stream action checks) so it only covers /aws/lambda/fp-worker-dev.

ID: R0-03 | Severity: high | File: infra/modules/worker/main.tf:42-44
Claim: aws_cloudwatch_log_group.worker omits retention_in_days, which defaults to never expire (infinite retention).
Violates: SPEC C-2 (also triggers Checkov CKV_AWS_66)
Verify: checkov -d infra --check CKV_AWS_66 or inspect retention_in_days in terraform plan
Fix: Add retention_in_days = 14 (or any integer between 7 and 14).

ID: R0-04 | Severity: high | File: infra/modules/worker/main.tf:1-3
Claim: The aws_s3_bucket.uploads bucket has no aws_s3_bucket_public_access_block resource blocking public access.
Violates: SPEC AC-3 (also triggers Checkov CKV2_AWS_6)
Verify: checkov -d infra --check CKV2_AWS_6
Fix: Add an aws_s3_bucket_public_access_block resource referencing aws_s3_bucket.uploads.id with block_public_acls, block_public_policy, ignore_public_acls, and restrict_public_buckets all set to true.

ID: R0-05 | Severity: high | File: infra/modules/worker/main.tf:1-3
Claim: The aws_s3_bucket.uploads bucket has no default server-side encryption configuration (aws_s3_bucket_server_side_encryption_configuration).
Violates: SPEC AC-3 (also triggers Checkov CKV_AWS_145 if KMS is required)
Verify: aws s3api get-bucket-encryption --bucket fp-uploads-dev or checkov -d infra --check CKV_AWS_145
Fix: Add an aws_s3_bucket_server_side_encryption_configuration resource for aws_s3_bucket.uploads.id with at least sse_algorithm = "AES256" (SSE-S3) or "aws:kms" if KMS is desired.

ID: R0-06 | Severity: medium | File: infra/modules/worker/main.tf:1
Claim: The diff introduces the worker module without the required DLQ CloudWatch alarm (ApproximateNumberOfMessagesVisible > 0) or the docs/runbooks/dlq.md redrive runbook.
Violates: SPEC C-4
Verify: Check for an aws_cloudwatch_metric_alarm targeting the DLQ metric and run test -f docs/runbooks/dlq.md.
Fix: If this PR is meant to complete the worker module, add the DLQ alarm resource and docs/runbooks/dlq.md; otherwise note in the PR description which follow-up milestone delivers C-4.

## Answers to Open Questions

1. Which Checkov failures are out of scope for a dev-tier portfolio project?

Out of scope (candidates to suppress):
- CKV_AWS_338 (CloudWatch log retention >= 1 year): Directly contradicts SPEC C-2, which mandates 7–14 days.
- CKV_AWS_144 (S3 cross-region replication): Overkill and adds unnecessary cost/complexity for a dev-tier single-region portfolio project.
- CKV_AWS_18 (S3 access logging): Extra bucket/management overhead not required by the spec for dev.
- CKV_AWS_158 (CloudWatch Log Group KMS encryption): Adds KMS key cost/policy complexity not required by the spec for dev.
- CKV_AWS_145 (S3 KMS encryption): Suppress only if you use SSE-S3 (AES256) to satisfy AC-3 cheaply; otherwise satisfy it with KMS.
- CKV2_AWS_61 (S3 lifecycle configuration) and CKV_AWS_21 (S3 versioning): Nice-to-have hardening, though not required by AC-3.
- CKV2_AWS_62 (S3 event notifications): Out of scope for this dummy diff if notifications are wired in a later module, though you will likely need it if uploads trigger the worker directly.

In scope (must fix, do NOT suppress): CKV_AWS_289, CKV_AWS_290, CKV_AWS_355, CKV_AWS_66, and CKV2_AWS_6 (all map directly to SPEC §3, C-2, AC-2, or AC-3).

2. Is the DynamoDB statement acceptable before the results table exists?

No. Both dynamodb:* and Resource = "*" violate SPEC §3 row 3 and AC-2 regardless of whether the table has been created yet. You can construct the exact expected ARN in Terraform (arn:aws:dynamodb:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:table/fp-results-dev), accept it as an input variable, or omit the DynamoDB statement entirely until the table exists.

## Checkov Suppressions Recommended for This Project
- CKV_AWS_338: Conflicts with SPEC C-2 (which mandates retention_in_days between 7 and 14, not >= 365).
- CKV_AWS_144: Cross-region replication is unnecessary cost/complexity for a dev-tier portfolio project.
- CKV_AWS_18: S3 access logging bucket is out of scope for dev-tier requirements.
- CKV_AWS_158: KMS encryption on dev Lambda logs adds unnecessary KMS cost/key management.
- CKV_AWS_145: Suppress only if using default AES256 (SSE-S3) encryption to satisfy AC-3 without KMS overhead.
- CKV_AWS_21 / CKV2_AWS_61: Optional for a dev upload bucket not mandated by the spec.
