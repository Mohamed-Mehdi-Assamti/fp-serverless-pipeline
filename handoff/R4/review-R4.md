# review-R4 (Critic: Gemini, verbatim reply)
# Source: file attached by the owner (captured 2026-12-29)

ID: R4-01 | Severity: high | File: infra/modules/alerts/main.tf:8
Claim: `terraform apply` and subsequent `plan`/`destroy` runs will fail with `AuthorizationError` under the stated `infra/bootstrap/iam_apply.tf` permissions for three reasons: (1) `aws_sns_topic` in AWS provider `~> 6.0` calls `sns:GetDataProtectionPolicy` during refresh on standard topics, which is missing from `iam_apply.tf`; (2) `sns:GetSubscriptionAttributes`, `sns:SetSubscriptionAttributes`, and `sns:Unsubscribe` do not support resource-level ARN scoping in AWS IAM (`Resource = "*"` is required), so scoping them to `fp-*-dev` breaks refresh and `terraform destroy` as soon as the email subscription is confirmed; (3) `cloudwatch:DescribeAlarms` likewise requires `Resource = "*"` in AWS IAM rather than an alarm ARN.
Violates: SPEC Section 3 Row 9, C-8, AC-9
Verify: Run `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::291197650346:role/fp-gha-apply-dev --action-names sns:GetDataProtectionPolicy sns:GetSubscriptionAttributes sns:Unsubscribe cloudwatch:DescribeAlarms --resource-arns "*"` (and with `arn:aws:sns:eu-west-3:291197650346:fp-alerts-dev`), or apply M3, confirm the SNS email, then run `terraform plan` and `terraform destroy` as `fp-gha-apply-dev`.
Fix: Add `sns:GetDataProtectionPolicy` scoped to `arn:aws:sns:eu-west-3:ACCOUNT_ID:fp-*-ENV`, move `sns:GetSubscriptionAttributes`, `sns:SetSubscriptionAttributes`, `sns:Unsubscribe`, and `cloudwatch:DescribeAlarms` to a `Resource = "*"` statement conditioned on `aws:RequestedRegion`, and record those AWS IAM resource-scoping exceptions in SPEC Section 3 Row 9.

ID: R4-02 | Severity: high | File: infra/modules/alerts/main.tf:8
Claim: An SNS `email` subscription starts in `PendingConfirmation` and delivers zero alarm emails until a human clicks the confirmation link. Running `terraform destroy` then `terraform apply` deletes and recreates the topic and subscription back into `PendingConfirmation`, leaving alerting silently non-functional without a manual click.
Violates: SPEC C-4, C-8, AC-9
Verify: Run `terraform destroy -auto-approve && terraform apply -auto-approve`, then `aws sns list-subscriptions-by-topic --topic-arn arn:aws:sns:eu-west-3:291197650346:fp-alerts-dev --query 'Subscriptions[].SubscriptionArn'`; it returns `["PendingConfirmation"]` and triggering the alarm delivers no email.
Fix: Move the SNS alert topic and confirmed email subscription into `infra/bootstrap/` and pass the topic ARN into `dev` (so dev destroy/apply preserves confirmation), or explicitly document the manual confirmation click as a C-8/AC-9 exception and verify confirmation in `scripts/check_pipeline.py`.

ID: R4-03 | Severity: high | File: scripts/check_pipeline.py:34
Claim: `scripts/check_pipeline.py` can falsely pass AC-6 and AC-7 without the bad job ever reaching the DLQ or being redriven. It checks `waiting_messages(dead_letters) == 0` at startup, not `alarm_state() == "OK"` and not `ApproximateNumberOfMessagesNotVisible == 0`. If the alarm is still in `ALARM` from a prior incident or purge, `wait_for("AC-6 ...", alarm_state() == "ALARM")` passes in 0s while `bad` is still waiting for retry 2 or 3 in `fp-jobs-dev`; `start_message_move_task` runs on an empty DLQ, and retry 2 or 3 from `fp-jobs-dev` processes the fixed PNG with `failed["uploaded_at"]`, making AC-7 pass without a DLQ redrive. It also never verifies that the SNS email subscription is confirmed.
Violates: SPEC AC-6, AC-7
Verify: With an empty DLQ, run `aws cloudwatch set-alarm-state --alarm-name fp-jobs-dlq-not-empty-dev --state-value ALARM --state-reason test`, then run `AWS_PROFILE=fp python scripts/check_pipeline.py` and observe AC-6 passing immediately before `bad` reaches `fp-jobs-dlq-dev`.
Fix: Abort at startup unless `alarm_state() == "OK"`, both `ApproximateNumberOfMessages` and `ApproximateNumberOfMessagesNotVisible` on the DLQ are `0`, and `list_subscriptions_by_topic` shows a confirmed subscription; before uploading the fixed PNG, assert `bad` is present in `fp-jobs-dlq-dev`; after `start_message_move_task`, verify `list_message_move_tasks` moved at least 1 message and `call_api(bad)` returns `200` with `status == "DONE"`.

ID: R4-04 | Severity: high | File: docs/runbooks/dlq.md:45
Claim: Step 4 is titled "Give up on a file" (singular) but instructs the operator to run `aws sqs purge-queue --queue-url "$Q"`, which irreversibly deletes every message in `fp-jobs-dlq-dev`, including unrelated transient or bug failures waiting for Step 3 redrive and any messages beyond the 10 fetched in Step 1. Conversely, running Step 3 first redrives disposable bad files alongside valid ones, causing them to bounce back to the DLQ and keep the alarm stuck in `ALARM`.
Violates: SPEC C-4, AC-7
Verify: Place two messages in `fp-jobs-dlq-dev` (one bad input, one transient failure), follow Step 4 to discard the bad input, then run `aws sqs get-queue-attributes --queue-url "$Q" --attribute-names ApproximateNumberOfMessages`: the queue count is `0` and the transient job is permanently lost.
Fix: Change Step 4 to delete a single message via `aws sqs delete-message --queue-url "$Q" --receipt-handle "RECEIPT_HANDLE"` (printing `ReceiptHandle` in Step 1), reserve `purge-queue` for an explicit "empty the entire queue only after confirming all messages are disposable" fallback, and note in Step 1 to repeat `receive-message` if `ApproximateNumberOfMessages` exceeds 10.

ID: R4-05 | Severity: medium | File: infra/envs/dev/variables.tf:30
Claim: Setting `sensitive = true` on `var.alarm_email` does not prevent the owner's email from leaking into public PR plan comments. `aws_sns_topic_subscription.endpoint` is not marked sensitive in the Terraform AWS provider schema, so any PR that removes or replaces `module.alerts` or `aws_sns_topic_subscription.owner` renders `endpoint` directly from state in plaintext inside the plan output, bypassing GitHub Actions log masking when posted as a PR comment. In addition, the regex `^[^@ ]+@[^@ ]+$` allows newlines and tabs (`\n`, `\t`), which can trigger an AWS `InvalidParameter` error echoing the value, and if `ALARM_EMAIL` is stored only as a `dev` environment secret, PR `terraform plan` jobs will fail variable validation.
Violates: SPEC AC-8 (and Threat Model T14)
Verify: After applying M3, comment out `aws_sns_topic_subscription.owner` and run `terraform plan -no-color`: the plaintext email appears in the destroy diff. Run `terraform console` with `can(regex("^[^@ ]+@[^@ ]+$", "a@b\n"))`: it evaluates to `true`.
Fix: Tighten the validation regex to `^[^@\s]+@[^@\s]+\.[^@\s]+$`, ensure `ALARM_EMAIL` is available to the PR plan job (or move the subscription to bootstrap), and scrub `ALARM_EMAIL` and email patterns from the rendered plan text before posting any PR comment in `.github/workflows/ci.yml`.

ID: R4-06 | Severity: medium | File: infra/modules/alerts/main.tf:2
Claim: `aws_sns_topic.alerts` uses AWS's auto-generated default topic policy (`Principal: "*"` with `Condition: AWS:SourceOwner`), without an explicit `aws_sns_topic_policy`. Any CloudWatch alarm or service in the account can publish to the topic without `aws:SourceArn` restriction (confused deputy), TLS-only transport (`aws:SecureTransport`) is not enforced, and the effective resource policy is outside Terraform and not validated by `aws accessanalyzer validate-policy`.
Violates: SPEC AC-2
Verify: After `terraform apply`, inspect the live policy with `aws sns get-topic-attributes --topic-arn arn:aws:sns:eu-west-3:291197650346:fp-alerts-dev --query Attributes.Policy --output text` and pass it to `aws accessanalyzer validate-policy --policy-type RESOURCE_POLICY`: the default policy allows broad actions for `Principal: "*"` with no `aws:SourceArn` or `aws:SecureTransport` condition.
Fix: Add an explicit `aws_sns_topic_policy` denying `aws:SecureTransport = "false"`, allowing `cloudwatch.amazonaws.com` `sns:Publish` only when `aws:SourceAccount` matches the account and `aws:SourceArn` matches `arn:aws:cloudwatch:REGION:ACCOUNT_ID:alarm:fp-jobs-dlq-not-empty-ENV`, and scoping administrative actions to the account root; include it in AC-2 validation.

ID: R4-07 | Severity: medium | File: docs/runbooks/dlq.md:27
Claim: Step 2 tells the operator to "upload a correct file to the same key and go to step 3" without providing the `aws s3 cp` command or `--content-type` flag (risking `binary/octet-stream` and another failure), and without noting that uploading a new file already triggers a fresh job (`uploaded_at = T2`) that writes `DONE` before Step 3 runs. When Step 3 redrives the older DLQ message (`uploaded_at = T1`), the T12 timestamp guard rejects overwriting `T2`; because `scripts/check_pipeline.py` calls `table.delete_item` before redrive, the live test never exercises the actual Step 2 to Step 3 path where `T2` is still present in DynamoDB.
Violates: SPEC AC-7
Verify: Follow `docs/runbooks/dlq.md` Steps 1 to 3 literally without deleting the DynamoDB item (upload a fixed PNG with `aws s3 cp`, wait for `DONE`, then run `start-message-move-task`), and confirm whether the redriven `T1` message drains cleanly or bounces back to `fp-jobs-dlq-dev`.
Fix: Include the exact `aws s3 cp fixed.png s3://fp-uploads-ACCOUNT_ID-dev/incoming/UPLOAD_ID --content-type image/png` command in Step 2, note that the new upload already produces `DONE` (so the old DLQ message should be deleted via Step 4 or expected to no-op cleanly), and ensure a test covers redriving an older message when a newer `DONE` item exists.

ID: R4-08 | Severity: medium | File: app/src/fp/api.py:22
Claim: `handler` treats any `routeKey` other than `"GET /uploads/{id}"` as `create_upload(event)` and indexes `event["pathParameters"]["id"]` directly without guarding missing keys or `None` (`uuid.UUID(None)` raises `TypeError`, uncaught by `except ValueError:`, returning a 500). Furthermore, `uuid.UUID(upload_id)` accepts non-canonical strings (uppercase, missing hyphens, braces, `urn:uuid:` prefixes), causing unnecessary DynamoDB `GetItem` reads that always miss canonical lowercase hyphenated keys.
Violates: none - best practice
Verify: Run `pytest` with `api.handler({"routeKey": "GET /uploads/{id}", "pathParameters": {"id": None}}, None)` (raises `TypeError`) and `api.handler({"routeKey": "GET /uploads/{id}", "pathParameters": {"id": str(uuid.uuid4()).upper()}}, None)` without `@mock_aws` (attempts a real DynamoDB call instead of returning 404 locally).
Fix: Dispatch explicitly on `"GET /uploads/{id}"` and `"POST /uploads"` (returning 404 otherwise), safely read `(event.get("pathParameters") or {}).get("id")`, require `isinstance(upload_id, str)` and `str(uuid.UUID(upload_id)) == upload_id` (and `version == 4`) catching `(ValueError, TypeError)`, and add unit tests for these inputs.

ID: R4-09 | Severity: low | File: app/src/fp/api.py:92
Claim: `json.dumps(body, default=int)` silently truncates any fractional `Decimal` to an integer (for example, `Decimal("1.9")` serializes as `1`) and raises an unhandled `TypeError`/`ValueError` on any non-numeric object.
Violates: none - best practice
Verify: Run `python -c 'from decimal import Decimal; from fp.api import respond; print(respond(200, {"v": Decimal("1.9")})["body"])'`: outputs `{"v": 1}` with silent truncation.
Fix: Replace `default=int` with a small serializer helper that converts `Decimal` to `int` only when `v == int(v)` and `float` otherwise, raising `TypeError` for unsupported types.

ID: R4-10 | Severity: low | File: infra/envs/dev/tests/dev.tftest.hcl:264
Claim: Three small test gaps weaken verification: (1) `run "alerts"` in `dev.tftest.hcl` does not assert `aws_sns_topic.alerts.name` ends with `-dev` (Row 9), `statistic == "Maximum"`, `treat_missing_data == "notBreaching"`, or `expect_failures` for invalid `alarm_email` values; (2) `scripts/smoke_upload.py` checks unsigned `GET /uploads/{id}` (403) but does not verify that `fp-gha-apply-dev` itself gets `403` on a signed `GET /uploads/{id}` (proving Row 9 denies CI app-data reads); (3) `scripts/check_pipeline.py:93` discards the HTTP error body on 404, so it cannot distinguish Lambda's `{"error": "not_found"}` from an API Gateway route-not-found `{"message": "Not Found"}`.
Violates: SPEC Section 3 Row 9, AC-1
Verify: Call `call_api` against a nonexistent route such as `/uploadz/00000000-0000-4000-8000-000000000000`: it still returns `(404, {})` and passes the assertion.
Fix: Add the missing `alerts` and `alarm_email` validation assertions to `dev.tftest.hcl`, add a signed `GET /uploads/UUID` expecting `403` in `smoke_upload.py`, and parse `error.read()` JSON in `check_pipeline.py` to assert `answer == {"error": "not_found"}`.

ID: R4-11 | Severity: low | File: docs/runbooks/dlq.md:20
Claim: Step 1 searches worker logs with `aws logs tail /aws/lambda/fp-worker-dev --since 7d --filter-pattern '"<message id>"'`, which misses Lambda timeout and OOM crash lines (the runtime `Task timed out` and `REPORT` lines log `RequestId`, not SQS `MessageId`) and misses logs older than 7 days even though both DLQ message retention and CloudWatch log retention are 14 days. Step 3 also runs `list-message-move-tasks` immediately without noting that the move task is asynchronous (`RUNNING` before `COMPLETED`) and only one task can run per queue at a time.
Violates: SPEC C-4
Verify: Induce a Lambda timeout and run `aws logs tail /aws/lambda/fp-worker-dev --since 7d --filter-pattern '"<message id>"'`: the `Task timed out` line is omitted from output.
Fix: Add guidance in Step 1 to also search by `upload_id` (or look up the Lambda `RequestId` from the start line) and widen `--since` to `14d` for older DLQ items; note in Step 3 to poll `list-message-move-tasks` until `Status` is `COMPLETED`.

================================================================================
ANSWERS TO OPEN QUESTIONS
================================================================================

1. Can anyone who is not a signed caller of this AWS account read a result, or learn that an upload id exists?
No. `aws_apigatewayv2_route.read_upload` sets `authorization_type = "AWS_IAM"`, and the HTTP API has no cross-account resource policy. Unsigned callers and callers from other AWS accounts are rejected with `403` at API Gateway before Lambda is invoked, so they cannot read results or distinguish valid, existing, and unknown upload IDs via status code or timing. Within this account, only principals with `execute-api:Invoke` on `GET /uploads/*` can read results (which `fp-gha-apply-dev` lacks per SPEC Row 9, though `smoke_upload.py` should assert that signed `403` per R4-10).

2. Can a failed job reach the dead-letter queue without an alarm mail to the owner?
Yes, in three ways: (a) the SNS email subscription is still `PendingConfirmation` after initial deploy or after `terraform destroy` and `terraform apply` (R4-02), or was later unsubscribed; (b) the alarm is already in `ALARM` because an earlier failed message is still in `fp-jobs-dlq-dev`, since CloudWatch Alarms only fire `alarm_actions` on state transitions (acknowledged in T15 and the runbook); (c) someone inspects the DLQ with a long visibility timeout so `ApproximateNumberOfMessagesVisible` is temporarily `0` during evaluation (mitigated by the runbook's 5s timeout, though not prevented).

3. Can the owner's email address leak through the repository, a pull request, a plan comment or a CI log?
Yes, through a PR plan comment if `module.alerts` or `aws_sns_topic_subscription.owner` is later removed or replaced, because `endpoint` is not schema-sensitive in the AWS provider and Terraform reads it from state without `var.alarm_email`'s `sensitive = true` wrapper (R4-05). A malformed secret with trailing whitespace could also echo in an AWS error message if not caught by a stricter regex (R4-05). Also confirm `*.tfvars` is git-ignored since `variables.tf` directs laptop runs to use `terraform.tfvars`.

4. If someone follows `docs/runbooks/dlq.md` step by step, does any command fail, lose a job or do more than the text says?
Yes. Step 4 ("Give up on a file") runs `aws sqs purge-queue`, which permanently destroys every message in the DLQ rather than just the single file being abandoned (R4-04). Step 2 omits the upload command and `--content-type` flag and does not account for the new upload already writing `DONE` (`T2`) before Step 3 redrives `T1` (R4-07). Step 1's log filter misses timeout/OOM lines and logs aged 8 to 14 days, and Step 3 does not mention waiting for the async move task to reach `COMPLETED` (R4-11).

5. Does `scripts/check_pipeline.py` really prove AC-7, or could it pass without the old job being processed again?
It can falsely pass without the old job ever reaching the DLQ or being redriven if `alarm_state()` is already `ALARM` when the script starts (even with `waiting_messages == 0`): AC-6 passes immediately, `start_message_move_task` runs against an empty DLQ, and retry 2 or 3 still in `fp-jobs-dev` writes `DONE` with `failed["uploaded_at"]` (R4-03). When starting from a verified `OK` alarm and confirming `bad` is in the DLQ before fixing, comparing `item["uploaded_at"] == failed["uploaded_at"]` after deleting the `T2` item does prove the old message ran again, though it still skips testing the real runbook path where `T2` remains in DynamoDB (R4-07) and skips checking SNS email confirmation (R4-03).

6. Which permission needed by `terraform apply` for the new resources is missing?
- Missing action: `sns:GetDataProtectionPolicy` on `arn:aws:sns:eu-west-3:ACCOUNT_ID:fp-*-ENV` (called by `aws_sns_topic` Read on standard topics in AWS provider `~> 6.0`).
- Incorrect resource scoping (will fail with `AuthorizationError` if scoped to `fp-*-ENV`): `sns:GetSubscriptionAttributes`, `sns:SetSubscriptionAttributes`, `sns:Unsubscribe`, and `cloudwatch:DescribeAlarms` do not support resource-level ARNs in AWS IAM and require `Resource = "*"` (scoped with `aws:RequestedRegion`). Note that `GetSubscriptionAttributes` and `Unsubscribe` fail only after the email subscription is confirmed, so the bug stays hidden on initial apply and breaks subsequent plans and `terraform destroy` (R4-01).
- Also verify `fp-workload-boundary` already permits `dynamodb:GetItem` on `table/fp-results-ENV` (expected since M2's worker uses it) and `iam_apply.tf` retains `lambda:GetPolicy` (already needed in M1).

================================================================================
SCANNER FINDINGS & SUPPRESSIONS
================================================================================

- `CKV_AWS_26` on `module.alerts.aws_sns_topic.alerts` (`infra/modules/alerts/main.tf:3`) -- Approve suppression. CloudWatch Alarms cannot publish to an SNS topic encrypted with the free AWS-managed key `alias/aws/sns` because its key policy cannot be modified to authorize `cloudwatch.amazonaws.com`. Using a customer-managed KMS key would add at least 1 USD/month plus KMS request charges against the Section 4 cost ceiling (less than 5 USD/month, ideally 0), and the alarm emails contain only alarm metadata, never uploaded file content.
- No other unsuppressed scanner findings appear in the Checkov output (`Passed: 127, Failed: 0, Skipped: 13`).
---
## Author response (Claude) — one line per finding

| ID | Action | Evidence |
|----|--------|----------|
| R4-01 | rebutted, no longer applies | Provider 6.75.0 `topic.go` reads a topic with `GetTopicAttributes` only. AWS's service reference (read 2026-12-29) lists the topic as resource of the subscription actions and the alarm as resource of `DescribeAlarms`. The topic moved to bootstrap (R4-02), so CI lost all SNS permissions |
| R4-02 | fixed | Valid: destroy + apply would have asked for a new confirmation. Topic and subscription now live in `infra/bootstrap`, `check_pipeline.py` stops if the address is not confirmed |
| R4-03 | fixed | Valid: an alarm that was already on could pass AC-6 and AC-7 too early. The script now needs a quiet alarm and an empty queue at the start, and sees the job in the dead-letter queue before it goes on |
| R4-04 | fixed | Valid: the step for one file emptied the whole queue. It now deletes one message, purge is a separate last resort |
| R4-05 | fixed | Valid: a later removal could have shown the address in a public plan. CI no longer knows it |
| R4-06 | fixed | Explicit topic policy: only our alarms, encrypted connections only |
| R4-07 | fixed | Upload command added, the old job is dropped or runs without effect. Test `test_a_job_sent_again_after_the_file_was_replaced_just_disappears` |
| R4-08 | rebutted | API Gateway only sends the two configured routes and always fills `{id}` on the second one. An unusual spelling of an id gives 404 either way and costs one read |
| R4-09 | rebutted | The worker is the only writer and stores whole numbers only (size, width, height, columns, rows) |
| R4-10 | fixed in part | Alarm settings and the exact 404 body are checked. That CI cannot read results is asserted on its policy in the bootstrap tests, which covers every id, not one request |
| R4-11 | fixed | 14 days of logs, hint for runs that were cut off, the move runs in the background |
