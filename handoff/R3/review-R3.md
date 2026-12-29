# review-R3 (Critic: Gemini, verbatim reply)
# Source: file attached by the owner (captured 2026-12-29)

ID: R3-01 | Severity: high | File: infra/modules/worker/main.tf:89
Claim: `aws_lambda_event_source_mapping.jobs` cannot be created, read, updated, deleted, or tagged (via provider `default_tags`, shown as `tags_all` in the plan) if `fp-gha-apply-dev` scopes Lambda event-source-mapping actions to `fp-*-dev`. AWS IAM requires `Resource = "*"` (conditioned on `lambda:FunctionArn`) for `lambda:CreateEventSourceMapping`, and UUID-based ARNs (`arn:aws:lambda:eu-west-3:ACCOUNT:event-source-mapping:*`) for `Get/Update/DeleteEventSourceMapping` plus `lambda:TagResource`, `lambda:UntagResource`, and `lambda:ListTags`. SPEC Section 3 Row 9 also lacks an exception for event-source-mapping ARNs.
Violates: SPEC Section 3 Row 9 and C-8 (`terraform destroy` then `terraform apply` reproducibility)
Verify: `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::291197650346:role/fp-gha-apply-dev --action-names lambda:CreateEventSourceMapping lambda:GetEventSourceMapping lambda:TagResource lambda:ListTags --resource-arns "*" "arn:aws:lambda:eu-west-3:291197650346:event-source-mapping:00000000-0000-0000-0000-000000000000"`
Fix: Add an event-source-mapping ARN exception to SPEC Section 3 Row 9 (alongside the API Gateway exception), and in `infra/bootstrap/iam_apply.tf` allow `lambda:CreateEventSourceMapping` on `*` conditioned on `lambda:FunctionArn = arn:aws:lambda:REGION:ACCOUNT:function:fp-*-ENV`, and `Get/Update/DeleteEventSourceMapping`, `TagResource`, `UntagResource`, `ListTags` on `arn:aws:lambda:REGION:ACCOUNT:event-source-mapping:*` (conditioned on `lambda:FunctionArn` or `aws:ResourceTag/env`).

ID: R3-02 | Severity: high | File: infra/modules/results/main.tf:2
Claim: Terraform's AWS provider calls `dynamodb:DescribeContinuousBackups`, `dynamodb:DescribeTimeToLive`, and `dynamodb:ListTagsOfResource` during `aws_dynamodb_table.results` create/refresh (visible from `point_in_time_recovery`, `ttl`, and `tags_all` in the plan), and calls `sqs:ListQueueTags` during `aws_sqs_queue` create/refresh (`infra/modules/queue/main.tf:2`). None of these are covered if `infra/bootstrap/iam_apply.tf` only grants `Create/Delete/DescribeTable/Update/TagResource/UntagResource` and `sqs:TagQueue/UntagQueue`.
Violates: SPEC Section 3 Row 9 and C-8
Verify: `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::291197650346:role/fp-gha-apply-dev --action-names dynamodb:DescribeContinuousBackups dynamodb:DescribeTimeToLive dynamodb:ListTagsOfResource sqs:ListQueueTags --resource-arns arn:aws:dynamodb:eu-west-3:291197650346:table/fp-results-dev arn:aws:sqs:eu-west-3:291197650346:fp-jobs-dev`
Fix: Add `dynamodb:DescribeContinuousBackups`, `dynamodb:DescribeTimeToLive`, and `dynamodb:ListTagsOfResource` on `table/fp-*-ENV` and `sqs:ListQueueTags` on `fp-*-ENV` in `infra/bootstrap/iam_apply.tf`, and cover them in bootstrap IAM tests.

ID: R3-03 | Severity: high | File: app/src/fp/file_details.py:43
Claim: `describe_csv` has three defects: (1) a UTF-8 BOM-only file (`b"\xef\xbb\xbf"`) decodes to `""` and is accepted as `DONE` with `{"columns": 0, "rows": 1}` because `+ 1` is added unconditionally; (2) Python's default `csv.field_size_limit()` (128 KiB) rejects valid CSVs under 10 MB that contain a single field larger than 128 KiB as `not_a_csv`; (3) worst-case 10 MB inputs such as 10.5M newlines (`b"\n" * 10MB`) or ~3.5M short fields on row 1 (`b"ab," * 3_495_253`) cause high CPU time (risking the 10s Lambda timeout on 1024 MB arm64) and ~30-40x memory amplification (~250-400 MB) by materializing the entire first row as a Python list.
Violates: none - best practice
Verify: `python -c 'from fp.file_details import describe_csv; assert describe_csv(b"\xef\xbb\xbf") == {"columns": 0, "rows": 1}; describe_csv(b"a," + b"x"*200_000)'` (first assertion passes unexpectedly; second raises `RejectedFile("not_a_csv")`) and time `describe_csv(b"\n" * (10 * 1024 * 1024))` on Lambda or equivalent ~0.6 vCPU.
Fix: Reject empty decoded text (`if not text: raise RejectedFile("not_a_csv")`), decide and document a deliberate `csv.field_size_limit` (or accept/document the 128 KiB cell cap), and avoid materializing unbounded row-1 lists or full 10.5M-row Python iterations (e.g., count newlines/columns with bounded iteration or cap rows/columns scanned).

ID: R3-04 | Severity: high | File: app/src/fp/worker.py:58
Claim: `save_result` executes an unconditional DynamoDB `put_item`. Because presigned POSTs can be reused for 5 minutes (threat model T7), SQS Standard queues do not guarantee ordering, and `maximum_concurrency = 2` allows two workers to process two uploads to the same `upload_id` concurrently, a slower worker holding an older object version can overwrite a newer `DONE` result with stale `sha256`/metadata or `FAILED`.
Violates: none - best practice
Verify: In `app/tests/test_worker.py`, simulate Worker A calling `get_object` on bad V1, then uploading valid `PNG` V2 and running Worker B to completion (`DONE`), then resuming Worker A's `save_result` — the DynamoDB row ends up `FAILED`.
Fix: Pass `record["eventTime"]` from the S3 event into `save_result`, store `source_event_time` on the item, add `ConditionExpression="attribute_not_exists(upload_id) OR source_event_time <= :t"`, and catch `ConditionalCheckFailedException` as a successful no-op.

ID: R3-05 | Severity: medium | File: app/src/fp/file_details.py:22
Claim: `describe_jpeg` accepts zero-dimension images (`width == 0` or `height == 0`, as does `describe_png` at line 19), does not reject invalid segment lengths under 2 bytes, does not stop at SOS (`0xDA`) or EOI (`0xD9`) or skip standalone markers (`0x01`, `0xD0..0xD8`), and allows ~10.5M Python loop iterations on a 10 MB `0xFF`-padded file or ~2.6M `int.from_bytes` slices on repeated 4-byte segments (`\xff\xfe\x00\x02`), risking the 10s worker timeout.
Violates: none - best practice
Verify: `python -c 'from fp.file_details import describe_jpeg, describe_png; assert describe_jpeg(b"\xff\xd8\xff\xc0\x00\x0b\x08\x00\x00\x00\x00") == {"width": 0, "height": 0}; assert describe_png(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR" + b"\0"*8) == {"width": 0, "height": 0}'`
Fix: Require `width > 0 and height > 0` in both `describe_png` and `describe_jpeg`, require `segment_len >= 2`, stop on `0xD9`/`0xDA`, advance by 2 on standalone markers (`0x01`, `0xD0..0xD8`), and cap JPEG header scanning (e.g., max segments or max 256 KiB scanned before SOF).

ID: R3-06 | Severity: medium | File: app/src/fp/worker.py:36
Claim: `process_message` raises on the first failing record inside `for record in notification["Records"]`, so if an S3 event bundles multiple records and the first fails, all subsequent valid records in that SQS message are never processed on any retry and land in the DLQ with no DynamoDB item. In addition, an S3 folder-creation event on `"incoming/"` produces an empty string `upload_id`, causing `save_result` to fail with DynamoDB `ValidationException` (partition keys cannot be empty).
Violates: none - best practice
Verify: Invoke `worker.handler` with one SQS message containing two S3 records (record 1 bad, record 2 valid CSV) and assert `result("good")` is `None`; also invoke `worker.process_file(BUCKET, "incoming/")` and observe `ClientError: ValidationException`.
Fix: Iterate through every record in `notification["Records"]`, collecting errors and re-raising only after the loop finishes; skip or reject empty `upload_id` before calling `save_result`.

ID: R3-07 | Severity: medium | File: infra/modules/queue/main.tf:3
Claim: Retention windows do not align across S3, the job queue, and the DLQ: `dead_letters` keeps messages for 14 days (`1209600`s) while `incoming/` objects expire after 7 days (SPEC C-7), making any DLQ message older than 7 days impossible to redrive; meanwhile `jobs` retains messages for only 4 days (`345600`s), so any backlog or worker outage exceeding 4 days causes SQS to silently drop jobs without moving them to the DLQ.
Violates: SPEC C-7 and C-4 (redrive recoverability)
Verify: Compare `infra/modules/queue/main.tf` line 4 (`1209600`s = 14 days) and line 10 (`345600`s = 4 days) against SPEC C-7 (7-day expiry under `incoming/`).
Fix: Set `jobs` retention to 7 days (matching C-7) or document the 4-day outage limit, and document in `docs/runbooks/dlq.md` (M3) that DLQ redrive must occur within 7 days of upload (and update the `CKV_AWS_28` comment in `infra/modules/results/main.tf` accordingly).

ID: R3-08 | Severity: medium | File: infra/modules/queue/main.tf:28
Claim: Neither `aws_sqs_queue_policy.jobs` nor `aws_sqs_queue.dead_letters` enforces TLS (`aws:SecureTransport`), and `aws_sqs_queue_policy.jobs` has no `Deny` statement restricting `sqs:SendMessage` from other same-account IAM principals that happen to hold `sqs:SendMessage`.
Violates: none - best practice (defense in depth for SPEC Section 3 Row 7)
Verify: Run `aws sqs send-message --queue-url <jobs_queue_url> --message-body '{"Records":[]}'` using any same-account IAM principal with `sqs:SendMessage` (e.g., admin) — SQS accepts the message.
Fix: Add a `Deny` statement with `Condition = { Bool = { "aws:SecureTransport" = "false" } }` to queue policies on both `jobs` and `dead_letters`. If restricting same-account `sqs:SendMessage` on `jobs` via an explicit `Deny`, exempt the operator/redrive role so manual DLQ redrive (`sqs:SendMessage` back to `jobs`) still works.

ID: R3-09 | Severity: medium | File: app/src/fp/worker.py:51
Claim: Re-raising `RejectedFile` after writing `status="FAILED"` forces SQS to retry deterministic client-input rejections 3 times before moving them to the DLQ, tripling S3 GET, 1024 MB Lambda GB-s, and DynamoDB WCU cost for every bad upload — and once M3 adds the C-4 DLQ alarm (`ApproximateNumberOfMessagesVisible` greater than 0), every malformed user upload will page the operator alongside genuine system failures.
Violates: SPEC Section 4 (cost efficiency) and C-4 (operational alarm hygiene; advisory if AC-6 intentionally uses a disguised file to prove DLQ delivery)
Verify: Run `scripts/check_pipeline.py` and inspect `/aws/lambda/fp-worker-dev` logs — the single bad upload is fetched, parsed, saved as `FAILED`, and logged as `job_failed` 3 times before hitting `fp-jobs-dlq-dev`.
Fix: If AC-6 does not strictly require disguised files in the DLQ, return cleanly after saving `FAILED` for `RejectedFile` and test AC-6 with a genuine processing fault (e.g., missing S3 object or malformed event); if AC-6 mandates disguised files in the DLQ, document the 3x retry cost and alarm-noise trade-off in `docs/threat-model.md`.

ID: R3-10 | Severity: medium | File: handoff/TURN.md:9
Claim: M2 introduces four billable resources (`aws_sqs_queue` x2 with continuous Lambda SQS polling, `aws_dynamodb_table.results`, `aws_lambda_function.worker` at 1024 MB arm64, and `aws_cloudwatch_log_group.worker`), but neither Infracost output nor a manual monthly cost estimate is attached to the PR/handoff.
Violates: SPEC Section 4 ("Infracost (or a manual estimate) attached to any PR that adds a billable resource")
Verify: `git diff main...HEAD | grep -iE 'infracost|usd|\$|/month'` returns no cost estimate for the new M2 resources.
Fix: Attach an Infracost output or manual monthly cost breakdown (idle SQS Lambda polling inside the 1M always-free tier, DynamoDB on-demand, 1024 MB arm64 Lambda GB-s including worst-case sustained saturation at `maximum_concurrency = 2`, and 14-day CloudWatch Logs).

ID: R3-11 | Severity: low | File: app/src/fp/worker.py:42
Claim: `file["Body"]` is never closed when `check_upload` raises `RejectedFile` before `.read()`, leaving the underlying urllib3 HTTP socket open until GC. Separately, `describe_pdf` (`app/src/fp/file_details.py:40`) does not validate the version bytes, accepting `b"%PDF-%%EOF"` with `pdf_version = "%%E"`.
Violates: none - best practice
Verify: `python -c 'from fp.file_details import describe_pdf; assert describe_pdf(b"%PDF-%%EOF") == {"pdf_version": "%%E"}'`
Fix: Wrap `file["Body"]` in `contextlib.closing(...)` in `process_file`, and validate `len(data) >= 13` and `re.fullmatch(rb"[12]\.\d", data[5:8])` in `describe_pdf`.

ID: R3-12 | Severity: low | File: infra/envs/dev/tests/dev.tftest.hcl:126
Claim: Terraform tests omit `module.results` entirely (no assertion on `billing_mode == "PAY_PER_REQUEST"` or `hash_key == "upload_id"`), do not verify `sqs_managed_sse_enabled == true` or `aws_sqs_queue_redrive_allow_policy.dead_letters` in `run "queue"`, and do not assert `batch_size == 1` in `run "worker"`. Python tests (`app/tests/test_worker.py`) omit BOM-only CSV, zero-dimension PNG/JPEG, greater-than-128 KiB CSV fields, empty `upload_id` (`incoming/`), multi-record S3 notifications, and a check that `set(DESCRIBERS) == set(DEFAULT_LIMITS.content_types)`.
Violates: none - best practice
Verify: `grep -nE 'results|sqs_managed_sse_enabled|redrive_allow_policy|batch_size' infra/envs/dev/tests/dev.tftest.hcl` shows no assertions covering those invariants.
Fix: Add a `run "results"` block and the missing assertions in `dev.tftest.hcl`, plus unit tests for the listed edge cases in `app/tests/test_worker.py`.

---

### Answers to Open Questions

1. Can a message that is not from our upload bucket reach the job queue?
   - External AWS accounts or other S3 buckets: No. `aws_sqs_queue_policy.jobs` constrains `s3.amazonaws.com` with both `aws:SourceArn = arn:aws:s3:::fp-uploads-<acct>-dev` and `aws:SourceAccount = <acct>`, blocking confused-deputy sends.
   - Other prefixes in our upload bucket: No via notifications (`filter_prefix = "incoming/"`), aside from S3's one-time `s3:TestEvent` (ignored by `worker.py`).
   - Same-account IAM principals: Yes (see R3-08). Because SQS allows access if an identity policy permits it and there is no explicit `Deny`, any same-account IAM identity with `sqs:SendMessage` (e.g., an admin user/role) can push arbitrary messages to `fp-jobs-dev`. None of the project's own Lambda or CI roles have `sqs:SendMessage`. (Note: if you add a `Deny` for non-S3 senders, exempt the operator role so DLQ redrive still works.)

2. Can a job be lost, or stay stuck without reaching the dead-letter queue after 3 tries?
   - Normal failure/timeout path: No. With `batch_size = 1`, `ReportBatchItemFailures`, `visibility_timeout_seconds = 60` (6x the 10s worker timeout), and `maxReceiveCount = 3`, a failing or timing-out job retries 3 times (~3 minutes) and moves to `fp-jobs-dlq-dev`.
   - Edge cases where jobs are lost or unrecoverable:
     - Outage or backlog longer than 4 days: `jobs` has `message_retention_seconds = 345600` (4 days); expired messages are silently deleted by SQS without entering the DLQ (R3-07).
     - DLQ redrive after Day 7: DLQ retains messages for 14 days, but S3 expires objects under `incoming/` after 7 days (C-7), so redriving after day 7 always fails (R3-07).
     - Multi-record S3 notifications: If record 1 raises, subsequent valid records in the same SQS message are never executed and go to the DLQ without a DynamoDB row (R3-06).
     - Account-level Lambda throttling: If another function exhausts the account's low concurrency quota, throttled SQS deliveries consume receive counts and send jobs to the DLQ without invoking the worker.

3. Is it safe if SQS delivers the same job twice or out of order?
   - Duplicate delivery of the same file: Safe — `put_item` writes the same `status`, `sha256`, `details`, `content_type`, and `size` (only `processed_at` changes).
   - Out-of-order or concurrent delivery for the same `upload_id`: Not safe (R3-04). Because presigned POSTs are reusable for 5 minutes (threat model T7) and `maximum_concurrency = 2`, two uploads to the same key can race, allowing a slower worker holding V1 to overwrite V2's newer `DONE` item via unconditional `put_item`.

4. Can an uploaded file crash the worker, exhaust its memory or time, or make it run very long?
   - Runtime cap and size guard: `timeout = 10`s hard-caps any single attempt, `maximum_concurrency = 2` caps parallel blast radius, and `worker.py` validates `file["ContentLength"]` before calling `file["Body"].read()`, preventing oversized direct S3 uploads from entering RAM.
   - Memory: Crafted 10 MB CSVs (e.g., ~3.5M short fields on row 1, or ASCII plus one 4-byte UTF-8 emoji forcing UCS-4 expansion across `decode` and `StringIO`) can amplify memory to ~250-400 MB — likely surviving 1024 MB RAM, but with ~30-40x amplification (R3-03).
   - Timeout / slow runs: Yes, borderline to likely (R3-03, R3-05). A 10 MB CSV of 10.5M newlines or a 10 MB JPEG with `0xFF` padding (~10.5M loop iterations) or 2.6M 4-byte segments, plus cold start, 10 MB S3 GET, and SHA-256 on 1024 MB arm64 (~0.58 vCPU), can approach or breach the 10s timeout (and then repeat 3 times).
   - Unexpected errors: Valid CSVs with any single cell over 128 KiB fail `csv.field_size_limit()` as `not_a_csv` (R3-03); an empty `"incoming/"` key crashes `put_item` with `ValidationException` (R3-06).

5. Which permission needed by `terraform apply` for the new resources is missing?
   - Lambda Event Source Mapping ARN scope and tag read (R3-01):
     - `lambda:CreateEventSourceMapping` requires `Resource = "*"` (scoped via `Condition` `lambda:FunctionArn = arn:aws:lambda:REGION:ACCOUNT:function:fp-*-ENV`), not a `fp-*-ENV` resource ARN.
     - `lambda:GetEventSourceMapping`, `lambda:UpdateEventSourceMapping`, `lambda:DeleteEventSourceMapping`, `lambda:TagResource`, `lambda:UntagResource`, and `lambda:ListTags` (needed for `tags_all`) must target `arn:aws:lambda:REGION:ACCOUNT:event-source-mapping:*` (UUID ARNs, not `fp-*-ENV`).
   - DynamoDB read/tag actions (R3-02): `dynamodb:DescribeContinuousBackups`, `dynamodb:DescribeTimeToLive`, and `dynamodb:ListTagsOfResource` on `table/fp-*-ENV`.
   - SQS tag read action (R3-02): `sqs:ListQueueTags` on `fp-*-ENV`.
   - (S3 notification calls `s3:PutBucketNotification` and `s3:GetBucketNotification`, which are already covered by `s3:PutBucket*` and `s3:GetBucket*`.)

---

### Checkov Scanner Suppressions Review

All 6 inline skips introduced or updated in M2 are justified and should remain suppressed:
- CKV_AWS_28 (`infra/modules/results/main.tf` — DynamoDB PITR): Approve. PITR adds ongoing cost for ephemeral dev metadata (update the comment to note that rebuild-from-S3 only works within the 7-day C-7 expiry window).
- CKV_AWS_119 (`infra/modules/results/main.tf` — DynamoDB CMK): Approve. AWS-owned encryption is enabled by default; a CMK adds $1/month plus API charges against the dev cost ceiling (SPEC Section 4).
- CKV2_AWS_62 (`infra/modules/storage/main.tf` — S3 event notifications): Approve. Confirmed false positive: `aws_s3_bucket_notification.uploads` now exists in `infra/modules/queue/main.tf`, which Checkov does not link across modules.
- CKV_AWS_115 (`infra/modules/worker/main.tf` — Lambda reserved concurrency): Approve. `scaling_config { maximum_concurrency = 2 }` limits concurrency without consuming scarce new-account reserved concurrency quota.
- CKV_AWS_116 (`infra/modules/worker/main.tf` — Lambda async DLQ): Approve. The worker is triggered synchronously via SQS Event Source Mapping and uses the SQS redrive policy (`fp-jobs-dlq-dev`, `maxReceiveCount = 3`) as its DLQ.
- CKV_AWS_173 (`infra/modules/worker/main.tf` — Lambda env var KMS): Approve. `RESULTS_TABLE` is a non-secret table name; avoids CMK cost.

(Minor doc cleanup: `docs/adr/0003-checkov-suppressions.md` line 19 still states that every new skip needs a line in `.checkov.yaml`, which contradicts keeping single-resource skips inline — update that sentence to allow inline `#checkov:skip` comments.)
---
## Author response (Claude) — one line per finding

| ID | Action | Evidence |
|----|--------|----------|
| R3-01 | rebutted, SPEC exception added | Critic saw only the diff. `iam_apply.tf` already has `LambdaEventSourceMappings` (on `*`, limited by `lambda:FunctionArn`) and `LambdaEventSourceMappingTags`. The missing exception in SPEC section 3 row 9 was real and is written now |
| R3-02 | rebutted | All four actions are already in `iam_apply.tf`, statements `SqsQueues` and `DynamodbTables` |
| R3-03 | fixed in part | A file with only a byte order mark is rejected, cells may be as large as the file. Speed and memory rebutted: the suggested 10 MB files were measured at 1.4 s and 407 MB at most on the author's machine, limits are 10 s and 1024 MB |
| R3-04 | fixed | The item keeps the upload time and a conditional write refuses older uploads. Test `test_an_older_upload_never_replaces_a_newer_result` |
| R3-05 | fixed in part | Images with width or height 0 are rejected. Segment lengths under 2 already end in `not_a_jpeg`, and the slowest crafted JPEG took 1.4 s |
| R3-06 | fixed in part | Every record of a message is processed before the message fails. A folder created by hand at `incoming/` has no upload id: it still ends in the dead-letter queue, where a person sees it. Upload links cannot create one |
| R3-07 | fixed | Jobs wait 7 days, as long as the file exists. The 7-day limit for a redrive goes into the runbook in M3 |
| R3-08 | fixed in part | Both queues refuse unencrypted connections. No deny for senders inside the account: only the owner's admin user can send, and an admin could remove the deny |
| R3-09 | rebutted, trade-off recorded | AC-6 asks for a malformed file in the dead-letter queue. Cost and alarm noise recorded in threat model T4 |
| R3-10 | fixed | `docs/cost.md` |
| R3-11 | fixed | The download is always closed, the PDF version must be digits |
| R3-12 | fixed | New `results` run and queue, batch size and edge case tests |

Also fixed: ADR 0003 contradicted itself about where skips are written. The worker tests now share one fake AWS,
because creating clients for every test was slow on a Windows disk.
