# review-R5 (Critic: Gemini, verbatim reply)
# Source: file attached by the owner (captured 2026-12-29)

ID: R5-01 | Severity: high | File: scripts/check_policies.py:40-44
Claim: `deployed_policies()` crashes on deployed resources that have no resource policy. `fp-jobs-dlq-dev` matches `QueueNamePrefix="fp-"` and has no queue policy, so `sqs.get_queue_attributes(...)["Attributes"]["Policy"]` raises `KeyError` and aborts before checking remaining queues and SNS topics. Likewise, `s3.get_bucket_policy(...)` raises `ClientError` (`NoSuchBucketPolicy`) on any `fp-*` bucket without a policy.
Violates: SPEC AC-2
Verify: Run `AWS_PROFILE=fp python scripts/check_policies.py` against dev (where `fp-jobs-dlq-dev` exists without a queue policy) and observe `KeyError: 'Attributes'` (or `'Policy'`).
Fix: Use `.get("Attributes", {}).get("Policy")` for SQS (and SNS) and skip when absent; catch `ClientError` with code `NoSuchBucketPolicy` on `s3.get_bucket_policy` and skip.

ID: R5-02 | Severity: high | File: scripts/check_policies.py:15-49
Claim: `check_policies.py` never inspects Lambda resource-based policies (`aws_lambda_permission`), such as API Gateway's invoke permission on `fp-api-dev`, because it only queries `iam`, `s3`, `sqs`, and `sns`.
Violates: SPEC AC-2
Verify: Run `aws lambda get-policy --function-name fp-api-dev --profile fp` to confirm a resource-based policy exists, then grep `scripts/check_policies.py` for `lambda` or `get_policy` (0 matches).
Fix: Add a `lambda` client, paginate `list_functions`, call `get_policy` for each `fp-*` function (ignoring `ResourceNotFoundException`), and yield `(f"lambda {fn}", policy, "RESOURCE_POLICY", None)`.

ID: R5-03 | Severity: medium | File: app/src/fp/worker.py:76-84
Claim: `with step("save result", upload_id):` is placed inside `try ... except ConditionalCheckFailedException`. When an out-of-order or duplicate SQS message triggers the expected conditional check failure (`newer_result_kept`), `step()` sees an unhandled exception escaping the block and reports `"fault": true` to X-Ray, creating false server-fault signals on healthy idempotent runs.
Violates: none - best practice
Verify: Add a test in `app/tests/test_worker.py` (with the `daemon` fixture from `test_tracing.py`) where `put_item` raises `ConditionalCheckFailedException`, then inspect the emitted `"save result"` subsegment and observe `segment["fault"] is True`.
Fix: Move `with step("save result", upload_id):` outside the `try ... except ConditionalCheckFailedException:` block so only unexpected DynamoDB errors mark the subsegment as a fault.

ID: R5-04 | Severity: medium | File: app/src/fp/tracing.py:31-39
Claim: `send()` claims to never fail, but only suppresses `(OSError, KeyError, ValueError)`. An out-of-range port (e.g., `127.0.0.1:70000`) raises `OverflowError`, and a non-JSON-serializable value in `details` raises `TypeError` inside `step()`'s `finally:` block, crashing the request or masking a real exception. In addition, `sender.sendto(..., (host, int(port)))` performs a synchronous DNS lookup with no socket timeout if `AWS_XRAY_DAEMON_ADDRESS` contains a hostname, and `split(":")` fails on IPv6 literals.
Violates: none - best practice
Verify: Run `python -c "import os; os.environ['_X_AMZN_TRACE_ID']='Root=1-2-3;Parent=4;Sampled=1'; os.environ['AWS_XRAY_DAEMON_ADDRESS']='127.0.0.1:70000'; from fp.tracing import step; cm=step('x','y'); cm.__enter__(); cm.__exit__(None,None,None)"` and observe `OverflowError`.
Fix: Broaden the guard in `send()` to `suppress(Exception)` (or explicitly include `OverflowError, TypeError`), parse with `rsplit(":", 1)`, and reject non-IP hosts (or validate with `ipaddress.ip_address`) so `sendto` never blocks on DNS.

ID: R5-05 | Severity: medium | File: scripts/check_pipeline.py:45,87-92
Claim: `wait_for("X-Ray shows the steps of the good file", lambda: traces_of(good), 120)` only checks that `TraceSummaries` is non-empty (at least 1 trace). Because `fp-api-dev` (`GET /uploads/{good}`) and `fp-worker-dev` emit separate traces (ADR 0005), this check still passes if X-Ray tracing is completely broken on one of the two Lambdas. It also never verifies that the expected subsegment names arrived, and relies on X-Ray's 1 req/s default sampling reservoir across back-to-back API calls.
Violates: none - best practice
Verify: Temporarily comment out `step` in `worker.py` (or `api.py`) and run `check_pipeline.py`: `traces_of(good)` still returns the single trace from the other Lambda and reports pass.
Fix: Wait until `traces_of(good)` returns traces covering both `fp-api-dev` and `fp-worker-dev` (via `batch_get_traces` or `ServiceIds`), and assert expected subsegment names (`read result`, `open file`, `check file`, `save result`) appear.

ID: R5-06 | Severity: medium | File: scripts/check_policies.py:27,42,45,54
Claim: `iam.list_role_policies`, `sqs.list_queues`, and `sns.list_topics` are unpaginated, so policies beyond page 1 can be silently skipped. Also, `main()` initializes `all_ok = True` and returns `0` even if `deployed_policies()` yields zero policies (e.g., wrong region or profile), and the script has no unit tests.
Violates: SPEC AC-2
Verify: Run `AWS_DEFAULT_REGION=ap-southeast-1 AWS_PROFILE=fp python scripts/check_policies.py` against an empty region or inspect `app/tests/` for any `test_check_policies.py` (none exists); `main()` exits `0` if zero policies are yielded.
Fix: Use boto3 paginators for `list_role_policies`, `list_queues`, and `list_topics`, fail (exit `1`) if zero policies are validated, and add unit tests in `app/tests/test_check_policies.py` covering missing SQS/S3 policies, Lambda policies, and forbidden findings.

ID: R5-07 | Severity: medium | File: infra/modules/dashboard/main.tf:6-13
Claim: The dashboard omits `fp-api` Lambda metrics (`Errors`, `Duration`, `Throttles`), `fp-worker` `Throttles` (which matters because `maximum_concurrency = 2` caps concurrency), DLQ queue depth (`ApproximateNumberOfMessagesVisible` on `fp-jobs-dlq`), and DynamoDB (`SystemErrors`, `ThrottledRequests`). The alarm widget only shows `OK`/`ALARM`, not whether 1 or 1,000 messages are stuck in the DLQ.
Violates: none - best practice
Verify: Run `terraform -chdir=infra/envs/dev test -filter=tests/dev.tftest.hcl` and inspect the metric list in `run "dashboard"` — neither `fp-api-dev`, `Throttles`, `fp-jobs-dlq-dev`, nor `AWS/DynamoDB` appears.
Fix: Add `fp-api` `Errors`/`Throttles`/`Duration`, `fp-worker` `Throttles`, `fp-jobs-dlq` `ApproximateNumberOfMessagesVisible`, and `AWS/DynamoDB` `SystemErrors`/`ThrottledRequests` widgets (total stays well under the 50-metric free-tier dashboard cap).

ID: R5-08 | Severity: medium | File: scripts/cost_report.py:20
Claim: `budget["CalculatedSpend"]["ActualSpend"]` uses direct key indexing, which raises `KeyError` on a freshly bootstrapped account or early in a billing period before AWS Budgets populates `CalculatedSpend`. The script also lacks unit tests.
Violates: SPEC section 4 (best practice for cost tooling)
Verify: Pass a mock `describe_budget` payload containing `{"Budget": {"BudgetLimit": {"Amount": "5", "Unit": "USD"}}}` (no `CalculatedSpend`, which is optional in the AWS Budgets API) to `cost_report.main()` and observe `KeyError: 'CalculatedSpend'`.
Fix: Read `ActualSpend` defensively with `.get("CalculatedSpend", {}).get("ActualSpend", {"Amount": "0", "Unit": limit["Unit"]})` and add a unit test covering missing `CalculatedSpend` and missing `accountPlanRemainingCredits`.

ID: R5-09 | Severity: low | File: app/src/fp/worker.py:60-64
Claim: Indenting `details = describe(content_type, data)` inside `with step("check file", upload_id), closing(file["Body"]) as body:` keeps the S3 streaming response open throughout CPU-bound parsing of up to 10 MB files, whereas before this diff `body` closed immediately after `body.read()`.
Violates: none - best practice
Verify: Mock `file["Body"].close` in `app/tests/test_worker.py` and assert it was called before `describe()` runs; it currently fails because `close()` runs after `describe()`.
Fix: Nest `with closing(file["Body"]) as body:` inside `with step("check file", upload_id):` and leave `details = describe(content_type, data)` inside `step(...)` but after the `closing(...)` block.

ID: R5-10 | Severity: low | File: app/src/fp/worker.py:54-56
Claim: `worker.py` passes `upload_id = key.removeprefix(DEFAULT_LIMITS.key_prefix)` into `step("open file", upload_id)` before `check_upload()` validates the key, so any non-UUID or sensitive object key uploaded directly to the bucket is sent verbatim as an X-Ray annotation (and keys exceeding 1,000 characters cause X-Ray to drop the subsegment). Additionally, `docs/threat-model.md:18` (T17) claims only step names, times, and `upload_id` reach X-Ray, overlooking that Lambda active tracing automatically records unhandled exception messages and stack traces (including `RejectedFile(reason)`) in the function segment's `cause`.
Violates: none - best practice (threat-model accuracy)
Verify: Trigger `process_file("b", "incoming/secret-filename.pdf", "2026-12-29T00:00:00Z")` with the `daemon` fixture and observe `annotations.upload_id == "secret-filename.pdf"`; run `check_pipeline.py` and inspect the `AWS::Lambda::Function` segment for the `bad` file in X-Ray to see the `RejectedFile` exception message and stack trace.
Fix: Validate or sanitize `upload_id` (e.g., UUID check or length cap) before passing it to `step()` in `worker.py`, and update T17 in `docs/threat-model.md` to document that Lambda active tracing also sends unhandled exception messages and stack traces (so `RejectedFile` reasons must never include file bytes).

ID: R5-11 | Severity: low | File: infra/envs/dev/tests/dev.tftest.hcl:89-97,239-247,299-325
Claim: The Terraform tests do not assert `tracing_config[0].mode == "Active"` in `run "api"` or `run "worker"`, and `run "dashboard"` filters only `if w.type == "metric"`, never asserting that the `alarm` widget exists or references `var.alarm_arn`.
Violates: none - best practice
Verify: Remove `tracing_config` from `infra/modules/api/main.tf` or remove the alarm widget from `infra/modules/dashboard/main.tf` and run `terraform -chdir=infra/envs/dev test` — all tests still pass.
Fix: Add `assert { condition = aws_lambda_function.api.tracing_config[0].mode == "Active" }` (and same for `worker`) plus an assertion in `run "dashboard"` verifying an `alarm` widget contains `var.alarm_arn`.

ID: R5-12 | Severity: low | File: docs/cost.md:27-33
Claim: The M4 cost table only estimates a quiet month (0 USD) and omits X-Ray from the `Worst case` section. Under X-Ray's default sampling rule (1 req/s reservoir plus 5% of excess), sustained load or a retry loop across both Lambdas can record up to ~2.63 million traces/month per function (~$12.60/month each above the 100,000 free tier at $5/million), exceeding the SPEC section 4 less-than-5 USD/month ceiling.
Violates: SPEC section 4
Verify: Calculate `1 trace/s * 2,628,000 s/month = 2.628M traces`; `(2.628 - 0.1) * $5 = $12.64/month` per function, which is omitted from `docs/cost.md` under `## Worst case`.
Fix: Document the worst-case X-Ray spend under the default sampling rule in `docs/cost.md` (and note a custom low-rate X-Ray sampling rule as the mitigation if traffic grows).

---

### Open Questions

1. **Can tracing ever make an upload, a job, or an API answer fail or get noticeably slower?**
   - **Failure:** In normal Lambda execution (where Lambda sets `AWS_XRAY_DAEMON_ADDRESS` to an IPv4:port like `169.254.79.129:2000` and `upload_id` is a `str`), `send()` will not fail requests, and if the X-Ray daemon or IAM permissions fail, traces drop asynchronously out-of-band. However, `tracing.py` currently does **not** catch `OverflowError` or `TypeError` inside `finally:` (see **R5-04**), so a malformed port or non-serializable value would crash the call.
   - **Latency:** Per-step UDP `sendto` to a local IPv4 address adds well under 1 ms per step (1 step in `api`, 3 in `worker`). Enabling `tracing_config { mode = "Active" }` adds modest cold-start overhead (roughly 20–100 ms to start the X-Ray daemon) and a small amount of memory (fine within 256 MB / 1024 MB). The only severe latency risk is if `AWS_XRAY_DAEMON_ADDRESS` is ever a hostname instead of an IP literal, in which case `sendto` blocks on synchronous DNS without a timeout (**R5-04**).

2. **Does anything other than step names, times, and the upload id reach X-Ray?**
   - **Yes.** First, because `tracing_config { mode = "Active" }` is enabled, the Lambda service itself emits `AWS::Lambda` and `AWS::Lambda::Function` segments containing function ARN, account ID, region, request ID, cold-start timing, and — critically — **unhandled exception types, messages (`str(error)`), and stack traces** whenever an exception escapes the handler (including `RejectedFile(reason)` in `worker.py:67` and any unexpected crash). Second, `worker.py:54-55` sends `key.removeprefix("incoming/")` before `check_upload()` validates the key, so non-UUID S3 object keys reach X-Ray (**R5-10**). Because the X-Ray SDK / boto3 patching is not used, file contents, S3 payloads, DynamoDB items, and HTTP headers/bodies do not reach X-Ray.

3. **Can `xray:PutTraceSegments` on `*` be used for something harmful, and is the region condition effective?**
   - **Harm potential:** It cannot read data, read other traces, or escalate IAM privileges. However, a compromised Lambda can (a) **poison observability** by forging arbitrary segments, service-map nodes, faults, or fake `upload_id` annotations for other workloads in the same account and region, and (b) cause **cost amplification (denial-of-wallet)** by calling `xray:PutTraceSegments` directly via boto3 (bypassing sampling) at high TPS, charging $5 per million traces beyond the 100k free tier (**R5-12**).
   - **Region condition effectiveness:** `aws:RequestedRegion = eu-west-3` **is effective** at blocking cross-region trace injection/spend (X-Ray endpoints enforce it, and `fp-workload-boundary` enforces it as a ceiling). It does **not** isolate workloads or cap spend *within* `eu-west-3`, because AWS IAM provides no resource-level ARN scoping for `PutTraceSegments` or `PutTelemetryRecords`.

4. **Which part of the pipeline can break without the dashboard or the alarm showing it?**
   - **S3 upload & S3-to-SQS notification path:** Failed presigned POSTs (CORS, expired link, size/type rejection, bucket policy error) or a broken S3 event notification leave no signal on the dashboard or alarm.
   - **API outage / `fp-api` failures:** Neither `fp-api` Lambda metrics nor API Gateway `5xx` alarms exist; a 100% broken API keeps the DLQ alarm `OK`.
   - **Worker stalling before DLQ:** If the SQS Event Source Mapping is disabled or fails permissions, messages sit in `fp-jobs` until retention expires and vanish silently — the queue charts climb on the dashboard, but **no alarm fires** because nothing reaches the DLQ.
   - **Throttling & concurrency cap (`maximum_concurrency = 2`):** Lambda `Throttles` and DynamoDB `ThrottledRequests`/`SystemErrors` are not charted (**R5-07**).
   - **Silent DynamoDB condition drops:** `ConditionalCheckFailedException` is swallowed (`newer_result_kept`), so clock-skew or timestamp-format bugs won't trigger errors or the DLQ.
   - **Alert delivery failure:** If the SNS email subscription is unconfirmed, removed, or fails (`NumberOfNotificationsFailed`), the dashboard shows the alarm in `ALARM` state, but no email reaches the owner.

5. **Does `scripts/check_policies.py` miss any policy of this project (SPEC AC-2)?**
   - **Yes — in three ways:**
     1. It completely omits **Lambda resource-based policies** (`aws_lambda_permission`, e.g., API Gateway's invoke permission on `fp-api-dev`) (**R5-02**).
     2. In practice it **crashes mid-run** on `fp-jobs-dlq-dev` (`KeyError` on missing queue policy) before reaching any queues listed after it and before reaching **SNS topic policies** at all (**R5-01**).
     3. Unpaginated `list_role_policies`, `list_queues`, and `list_topics` can silently omit policies on larger pages (**R5-06**).
   - Note: `validatePolicyResourceType=None` for SQS, SNS, and Lambda is correct (Access Analyzer does not define resource-type enums for those three services). AWS-managed policies like `ReadOnlyAccess` on `fp-gha-plan` are intentionally outside local policy checks.

6. **Which permission needed by `terraform apply` for the new resources is missing?**
   - **None are missing in the code itself once `infra/bootstrap` is applied:** `aws_cloudwatch_dashboard` calls `cloudwatch:PutDashboard`, `cloudwatch:GetDashboard`, and `cloudwatch:DeleteDashboards`, all three of which support the regionless dashboard ARN (`arn:aws:cloudwatch::<acct>:dashboard/fp-*-<env>`) and are added in `infra/bootstrap/iam_apply.tf:238-242`. Enabling `tracing_config { mode = "Active" }` on `aws_lambda_function` does not require `xray:*` permissions on the `fp-gha-apply-dev` deployer role — only `lambda:UpdateFunctionConfiguration`, `lambda:UpdateFunctionCode`, `lambda:GetFunction`, and `iam:PutRolePolicy` (all already present).
   - **Operational caveat (deployment order):** Because `infra/bootstrap` is applied locally (SPEC C-6), you **must** run `terraform apply` in `infra/bootstrap` from your laptop **before** CI runs `apply` on `infra/envs/dev`. Otherwise, CI `apply` will fail with `AccessDenied` on `cloudwatch:PutDashboard`, and even if dashboards were skipped, the un-updated `fp-workload-boundary` would silently deny `xray:PutTraceSegments` and `xray:PutTelemetryRecords` at runtime (while PR `terraform plan` via `fp-gha-plan` / `ReadOnlyAccess` would still pass and hide the gap).

---

### Scanner Findings & Suppressions

- Checkov reports `Passed checks: 129, Failed checks: 0, Skipped checks: 13`.
- **No new suppressions are needed or recommended for M4.**
- Removing `CKV_AWS_50` from `.checkov.yaml` is the right call now that both Lambdas enable active tracing, ensuring future Lambdas cannot regress.
- `SendTraces` (`xray:PutTraceSegments`, `xray:PutTelemetryRecords` on `*` with `aws:RequestedRegion = var.region`) passes Checkov cleanly without any suppression because the actions are non-restrictable and region-constrained.
---
## Author response (Claude) — one line per finding

| ID | Action | Evidence |
|----|--------|----------|
| R5-01 | rebutted | The dead-letter queue has a policy since M2 (`infra/modules/queue/main.tf`, `aws_sqs_queue_policy.dead_letters`), and so have both buckets. The diff did not show them. A missing one means someone removed it, so stopping loudly is right |
| R5-02 | fixed | Valid: the policy that lets API Gateway call `fp-api` was not checked |
| R5-03 | fixed | Valid: keeping a newer result showed up as an error in X-Ray. Test `test_a_job_sent_again_after_the_file_was_replaced_just_disappears` |
| R5-04 | fixed in part | `send` now ignores every error, test with port 70000. The address comes from Lambda and is an IPv4 address, so names and IPv6 are not handled |
| R5-05 | fixed | Valid: the live check now wants a trace from each function. Only our own steps carry the upload id, so a match proves the steps were sent |
| R5-06 | fixed in part | All lists read every page, and the check fails if a kind of policy is missing (wrong region). No unit test: the script only reads AWS and the live run is its test |
| R5-07 | fixed in part | Added dead-letter queue depth and refused worker runs. Errors of `fp-api` already show as 5xx, errors of DynamoDB as worker or API errors |
| R5-08 | fixed | AWS may leave the amount out |
| R5-09 | fixed | The download closes before the file is checked, as before M4 |
| R5-10 | fixed in part | The threat model now names what Lambda adds. The worker catches its errors, so `RejectedFile` never leaves the handler. Keys come from our API, or from someone with AWS rights to the bucket, and the same id is already in the table and the logs |
| R5-11 | fixed | Tracing mode and the alarm widget are asserted |
| R5-12 | fixed | Valid: about 13 USD per function in the worst case, now in `docs/cost.md` |

From open question 4, not a numbered finding: a stopped worker let jobs wait and vanish after 7 days without a mail.
New alarm `fp-jobs-stuck-dev` (a job older than 15 minutes) and section 0 in the runbook.
