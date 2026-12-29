# review-R2 (Critic: Gemini, verbatim reply)
# Source: manual paste by the owner (captured 2026-12-29)

ID: R2-01 | Severity: critical | File: infra/bootstrap/iam_apply.tf:133
Claim: `CreateHttpApis` (line 133) and `ChangeOwnHttpApis` (line 144) condition access on `apigateway:Request/ApiName` and `apigateway:Resource/ApiName`, which do not exist in AWS IAM. Amazon API Gateway management (`apigateway`) defines no name condition keys (only global and tag keys such as `aws:RequestTag/*`, `aws:ResourceTag/*`, and `aws:TagKeys`), so `StringLike` will always evaluate to false and fail both `terraform apply` and `terraform destroy` on `aws_apigatewayv2_api.api` with `AccessDeniedException`.
Violates: SPEC C-8, SPEC section 3 row 9
Verify: Export the rendered policy JSON for `data.aws_iam_policy_document.apply["dev"].json` and run `aws accessanalyzer validate-policy --policy-type IDENTITY_POLICY --policy-document file://apply-dev.json` (reports invalid condition keys), or run `terraform -chdir=infra/envs/dev apply` using `fp-gha-apply-dev`.
Fix: Replace the invalid `apigateway:*/ApiName` conditions with ABAC tag conditions matching `default_tags`: on `CreateHttpApis` require `StringEquals` for `aws:RequestTag/project = fp` and `aws:RequestTag/env = ${each.key}`; on `ChangeOwnHttpApis` require `StringEquals` for `aws:ResourceTag/project = fp` and `aws:ResourceTag/env = ${each.key}`; pin the ARN region to `var.region` instead of `*`.

ID: R2-02 | Severity: high | File: infra/bootstrap/iam_apply.tf:149
Claim: `HttpApiParts` (lines 149-155) and `TagHttpApis` (lines 163-167) allow `POST`, `PUT`, `PATCH`, and `DELETE` across all regions (`*`) and all APIs (`/apis/*/routes*`, `/apis/*/integrations*`, `/apis/*/stages*`, `/tags/*`) with no IAM conditions. `fp-gha-apply-dev` can delete or hijack routes, integrations, and stages of any other environment's API (e.g., `prod`) and overwrite tags on any API Gateway resource (which also bypasses ABAC tag conditions once R2-01 is fixed).
Violates: SPEC section 3 row 9 (`fp-*-{env}` only)
Verify: Run `aws iam simulate-principal-policy --policy-source-arn arn:aws:iam::291197650346:role/fp-gha-apply-dev --action-names apigateway:DELETE --resource-arns arn:aws:apigateway:eu-west-3::/apis/otherapiid/routes/r1 arn:aws:apigateway:eu-west-3::/tags/arn:aws:apigateway:eu-west-3::/apis/otherapiid` and confirm both evaluate to `allowed`.
Fix: Pin all five API Gateway statements to `var.region`; condition `TagHttpApis` and stage mutations on `aws:ResourceTag/project = fp`, `aws:ResourceTag/env = ${each.key}`, `aws:RequestTag/project = fp`, and `aws:RequestTag/env = ${each.key}` (plus deny altering `project`/`env` tag values); for `/routes*` and `/integrations*` where AWS IAM does not evaluate parent API tags, either isolate environments by AWS account or record an explicit SPEC section 3 row 9 exception.

ID: R2-03 | Severity: high | File: infra/modules/api/main.tf:102
Claim: The `1 req/s` (burst 5) HTTP API throttle and 5-minute presigned POST TTL do not keep worst-case anonymous flood costs under the SPEC dev ceiling of 5 USD/month. First, even without reusing URLs, `1 req/s` produces 86,400 10 MB uploads/day retained for 7 days (roughly 6 TB steady-state S3 Standard storage, around 145 USD/month in `eu-west-3`, plus ~17 USD/month in S3 POST, API Gateway, Lambda, and Logs). Second, S3 presigned POSTs are stateless and reusable for their full 300-second lifetime, so a single `POST /uploads` call lets an attacker send thousands of POSTs/second directly to S3 bypassing the API throttle (at 1,000 POST/s, ~432 USD/day in S3 POST fees alone, and in M2 multiplying SQS, Worker Lambda, and DynamoDB spend).
Violates: SPEC section 4 (Dev target less than 5 USD/month)
Verify: Request one presigned POST from `POST /uploads`, submit the same multipart payload twice consecutively to the returned S3 URL, and observe HTTP 204 both times; compute `86400 * 7 * 0.01 GB * 0.024 USD` (~145 USD/month) for un-reused storage alone.
Fix: Shorten `URL_LIFETIME_SECONDS` (e.g., 60 s), lower dev throttle or gate the public endpoint (e.g., lightweight shared header/API key or CloudFront/WAF rate limit), and document the residual unauthenticated-public-endpoint and reusable-POST cost risk in `docs/threat-model.md` T7 (noting AWS Budgets alerts do not stop spend).

ID: R2-04 | Severity: high | File: .github/workflows/ci.yml:168
Claim: The `apply` job runs an unpinned `pip install urllib3` and executes `scripts/smoke_upload.py` in the same job after `aws-actions/configure-aws-credentials`, while live `fp-gha-apply-dev` AWS credentials remain in `$GITHUB_ENV`. A compromised package release executes with dev deploy privileges; additionally, workflow actions (`@v7`, `@v6`, `@v4`) use mutable major tags rather than immutable commit SHAs.
Violates: none - best practice
Verify: Inspect `.github/workflows/ci.yml:145-170` or print `env | grep ^AWS_` immediately before `pip install urllib3` in a dry run to confirm active `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, and `AWS_SESSION_TOKEN` are exposed to `pip`.
Fix: Split the smoke test into a separate `smoke` job (`needs: [apply]`, `permissions: {}`) receiving `api_url` via job outputs so it holds no AWS credentials; remove unpinned `pip install urllib3` in favor of Python stdlib or a hash-pinned requirements file; pin all GitHub Actions to 40-character commit SHAs.

ID: R2-05 | Severity: high | File: infra/bootstrap/iam_apply.tf:122
Claim: M1 introduces `aws_lambda_permission.api_gateway`, `aws_s3_bucket_ownership_controls.uploads`, `aws_s3_bucket_policy.uploads`, `default_tags` on `aws_cloudwatch_log_group.api`, and `force_destroy = true` on `aws_s3_bucket.uploads` (which `smoke_upload.py` populates right after apply), yet this diff only adds API Gateway statements to `iam_apply.tf`. Without `lambda:AddPermission`/`RemovePermission`/`GetPolicy` (unneeded before Q-2), `s3:Put/Get/DeleteBucketOwnershipControls`, `s3:Put/Get/DeleteBucketPolicy`, `logs:TagResource`/`UntagResource`/`ListTagsForResource`, and `s3:ListBucket`/`ListBucketVersions`/`ListBucketMultipartUploads`/`DeleteObject`/`DeleteObjectVersion`/`AbortMultipartUpload` for `force_destroy = true`, `terraform apply` or `terraform destroy` will fail with `AccessDenied`.
Violates: SPEC C-8, SPEC section 3 row 9
Verify: Run `grep -E 'AddPermission|RemovePermission|GetPolicy|OwnershipControls|PutBucketPolicy|DeleteObject|ListBucket|TagResource' infra/bootstrap/iam_apply.tf`, then run `terraform -chdir=infra/envs/dev apply`, `python scripts/smoke_upload.py "$API_URL"`, and `terraform -chdir=infra/envs/dev destroy` assuming `fp-gha-apply-dev`.
Fix: Add every missing action above to `infra/bootstrap/iam_apply.tf` scoped to `fp-*-${each.key}` resources (restricting `s3:DeleteObject*` / `AbortMultipartUpload` to `fp-uploads-${local.acct}-dev/*` only, with no `s3:GetObject`, and recording this `force_destroy` delete-only exception in SPEC section 3 row 9).

ID: R2-06 | Severity: medium | File: infra/bootstrap/tests/iam.tftest.hcl:129
Claim: The API Gateway IAM test produces a false green: it only checks `values(s.Condition.StringLike)[0] == "fp-*-dev"` without validating the condition key name (allowing nonexistent `apigateway:*/ApiName` keys to pass), and it completely skips `HttpApiParts` and `TagHttpApis` because their resources do not match the two-element literal set `["arn:aws:apigateway:*::/apis", "arn:aws:apigateway:*::/apis/*"]`.
Violates: SPEC section 3 row 9 (missing test coverage)
Verify: Run `terraform -chdir=infra/bootstrap test` and confirm `apply_role` passes despite invalid condition keys and unconditioned `HttpApiParts`/`TagHttpApis`.
Fix: Assert exact valid condition keys (`aws:RequestTag/project`, `aws:RequestTag/env`, `aws:ResourceTag/project`, `aws:ResourceTag/env`), assert region scoping on all `apigateway:*` statements, assert tag conditions on `TagHttpApis`, and run `aws accessanalyzer validate-policy` against the rendered policy JSON.

ID: R2-07 | Severity: medium | File: infra/envs/dev/tests/dev.tftest.hcl:67
Claim: `dev.tftest.hcl` misses key SPEC guardrails: `api` asserts `Action` names on `aws_iam_role_policy.api` without checking `Resource` ARNs or `Effect` (a wildcard `"*"` or bucket-root `s3:PutObject` would pass), and never checks empty `vpc_config` (C-1), `throttling_burst_limit`, or `aws_lambda_permission.source_arn`; `storage` asserts `expiration.days == 7` without checking `filter.prefix == "incoming/"`, `status == "Enabled"`, `DenyInsecureTransport`, or `BucketOwnerEnforced`.
Violates: SPEC section 3 rows 1 and 4, C-1, C-7 (missing test coverage)
Verify: Temporarily change `Resource` in `infra/modules/api/main.tf:44` to `"*"` or remove `filter { prefix = "incoming/" }` in `infra/modules/storage/main.tf:38` and run `terraform -chdir=infra/envs/dev test` — both assertions still pass.
Fix: Add assertions in `dev.tftest.hcl` checking exact `Effect == "Allow"` and exact `Resource` ARNs for `PresignUploads` and `WriteOwnLogs`, `filter.prefix == "incoming/"` and `status == "Enabled"` on the lifecycle rule, `DenyInsecureTransport` bucket policy, `BucketOwnerEnforced`, `throttling_burst_limit`, scoped `source_arn`, and zero `vpc_config` blocks.

ID: R2-08 | Severity: medium | File: scripts/smoke_upload.py:32
Claim: `smoke_upload.py` omits request timeouts and uses default `urllib3` retries on S3 POSTs; when S3 rejects the oversized `TOO_BIG` upload early, S3 can reset the TCP stream before the full 10 MB body finishes, causing `urllib3` to retry and raise `MaxRetryError`/`ProtocolError` instead of returning HTTP 400. It also crashes on non-JSON gateway responses at line 23 and never tests key tampering outside `incoming/`, 0-byte rejection, unauthenticated S3 `GET` denial, or plain-HTTP rejection.
Violates: SPEC C-3, C-7 (failure mode and missing test coverage)
Verify: Inspect `scripts/smoke_upload.py:20-53`; run against a live endpoint with a 0-byte payload or tampered `fields["key"] = "outside/test.csv"` (neither is covered) and observe unguarded `json.loads` if an upstream returns non-JSON.
Fix: Set explicit `timeout=urllib3.Timeout(connect=5.0, read=30.0)` and `retries=False` on S3 POST requests (handling early connection reset on oversized uploads gracefully), guard `json.loads` on non-2xx responses, and add checks for tampered `key` (403), 0-byte upload (400), direct unauthenticated `GET` on the uploaded object (403), and plain `http://` upload (403).

ID: R2-09 | Severity: low | File: .checkov.yaml:14
Claim: `CKV_AWS_115` (Lambda reserved concurrency) and `CKV_AWS_173` (KMS for Lambda env vars) are suppressed globally in `.checkov.yaml`, which will silently hide them for future M2/M3 Lambdas (`fp-worker` is driven by SQS rather than the API throttle, and later functions may hold different env vars). `CKV2_AWS_62` also remains globally skipped with a stale comment stating "upload bucket sets them in M1" when notifications were deferred to M2.
Violates: none - best practice
Verify: Run `checkov --config-file .checkov.yaml -d infra/modules/storage` and confirm `CKV2_AWS_62` is silently suppressed on the upload bucket with no M2 reminder.
Fix: Move `CKV_AWS_115`, `CKV_AWS_173`, and `CKV2_AWS_62` (state bucket only) to inline `#checkov:skip=...` annotations on the specific resources that justify them, and plan SQS event source mapping `maximum_concurrency` for M2 `fp-worker`.

ID: R2-10 | Severity: low | File: app/tests/test_api.py:30
Claim: Unit tests only verify `image/png` and `text/csv`, leaving `image/jpeg` and `application/pdf` from the C-3 default allowlist and `expires_in == 300` untested. Separately, `.github/workflows/ci.yml:132` gates `apply` on `github.event_name == 'push' && vars.TF_STATE_BUCKET != ''` without explicitly checking `github.ref == 'refs/heads/main'` or `vars.AWS_APPLY_ROLE_ARN != ''`, and the first merge will fail unless local `infra/bootstrap` is applied before approving the `dev` environment deploy.
Violates: SPEC C-3 (missing test coverage), best practice
Verify: Run `pytest app/tests/test_api.py -v` (confirm `image/jpeg` and `application/pdf` never run) and inspect `.github/workflows/ci.yml:132`.
Fix: Parametrize the happy-path test across all four C-3 content types and assert `body["expires_in"] == 300`; add `github.ref == 'refs/heads/main' && vars.AWS_APPLY_ROLE_ARN != ''` to the `apply` job condition and note the bootstrap-first apply order in `handoff/TURN.md`.

---

### Open Questions

1. Can `fp-gha-apply-{env}` create, change or delete an API that is not named `fp-*-{env}`?
   - API object itself (`POST /apis`, `PATCH/DELETE /apis/{id}`): Currently it cannot create, change, or delete *any* API — including its own — because `apigateway:Request/ApiName` and `apigateway:Resource/ApiName` do not exist in AWS IAM (`R2-01`).
   - Inside any API and on tags: Yes. `HttpApiParts` and `TagHttpApis` have no conditions and use `*` for region and API ID, so `fp-gha-apply-dev` can modify or delete routes, integrations, stages, and tags on *any* API Gateway API in the account (`R2-02`).

2. Can a caller of `POST /uploads` write outside `incoming/`, exceed 10 MB, or use a content type outside the allowlist?
   - Write outside `incoming/`: No. The presigned POST policy pins exact `{"key": "incoming/{uuid}"}` and the Lambda role only holds `s3:PutObject` on `incoming/*`.
   - Exceed 10 MB: No for a single object (`["content-length-range", 1, 10485760]` is enforced by S3). However, the caller can reuse the same presigned POST repeatedly for 300 seconds or request 1 new 10 MB slot per second (`R2-03`).
   - Content type outside the allowlist: No for the `Content-Type` form field/metadata (checked in `api.py` and locked in the S3 policy). Yes for the actual file bytes: S3 does not inspect magic bytes, so a caller can declare `image/png` and upload 10 MB of HTML, executables, or arbitrary binary data (low risk while the bucket is private in M1, must be handled safely by the M2 worker).

3. Which permission needed by `terraform apply` or `destroy` for `infra/envs/dev` is missing from `infra/bootstrap/iam_apply.tf`?
   - Proven broken in this diff: Working `apigateway:POST` on `/apis` and `apigateway:PATCH`/`DELETE` on `/apis/*` (blocked by invalid `apigateway:*/ApiName` condition keys, `R2-01`).
   - Absent from this diff and required by the 15 planned resources (verify against lines 1-121 of `iam_apply.tf`):
     - `lambda:AddPermission`, `lambda:RemovePermission`, `lambda:GetPolicy` (for `aws_lambda_permission.api_gateway`).
     - `s3:ListBucket`, `s3:ListBucketVersions`, `s3:ListBucketMultipartUploads`, `s3:DeleteObject`, `s3:DeleteObjectVersion`, `s3:AbortMultipartUpload` on `fp-uploads-{acct}-dev` (for `terraform destroy` with `force_destroy = true` once `smoke_upload.py` uploads a file, `R2-05`).
     - `s3:PutBucketOwnershipControls`, `s3:GetBucketOwnershipControls`, `s3:DeleteBucketOwnershipControls` (for `aws_s3_bucket_ownership_controls.uploads`).
     - `s3:PutBucketPolicy`, `s3:GetBucketPolicy`, `s3:DeleteBucketPolicy` (for `aws_s3_bucket_policy.uploads`).
     - `logs:TagResource`, `logs:UntagResource`, `logs:ListTagsForResource` (for AWS provider v6 `default_tags` on `aws_cloudwatch_log_group.api`).

4. What is the worst-case cost of an anonymous flood at the configured throttle, and is it acceptable for a dev account on the Free plan?
   - At 1 req/s without URL reuse: 86,400 uploads/day x 10 MB x 7-day retention = ~6 TB steady-state S3 Standard storage (~145 USD/month in `eu-west-3`), plus ~13 USD/month S3 POSTs, ~2.60 USD HTTP API, ~1.40 USD Lambda, and ~0.40 USD CloudWatch Logs = ~162 USD/month (~32x the SPEC 5 USD/month target).
   - With presigned-POST reuse (true worst case): A single 300 s presigned POST bypasses the API throttle completely. Hammering S3 at 1,000 POST/s = 86.4M POSTs/day = ~432 USD/day (~12,960 USD/month) in S3 POST charges alone (up to 3,500 POST/s per prefix = ~1,512 USD/day), and will amplify SQS/Worker/DynamoDB charges in M2.
   - Acceptable? No. Even without reuse it breaks SPEC section 4 and burns Free Plan credits quickly; with reuse it exhausts credits in hours while budget emails lag behind spend.

5. Are any of the new Checkov skips hiding a real problem?
   - Flagged / do not suppress as currently written:
     - `CKV_AWS_76` (API Gateway access logs, inline): Avoiding `*` log-delivery CI permissions is technically sound, but skipping access logs leaves zero visibility into `429` throttles, `400` rejections, `404` probes, or attacker IPs. Keep only if documented as an explicit blind spot in `docs/threat-model.md`.
     - `CKV_AWS_309` (no route auth, inline): Allowed by SPEC section 1, but its justification ("The throttle below limits abuse") masks `R2-03`. Update the rationale once `R2-03` is addressed.
     - `CKV_AWS_115` and `CKV_AWS_173` (global in `.checkov.yaml`): Reasonable on `fp-api` today (quota-10 new account; non-secret bucket name), but global skips hide concurrency limits for M2 `fp-worker` and env-var encryption on future functions. Move inline (`R2-09`).
     - `CKV2_AWS_62` (global in `.checkov.yaml`): Stale M1 comment; scope inline to the state bucket so M2 enforces upload-bucket notifications (`R2-09`).
   - Acceptable suppressions (keep):
     - `CKV_AWS_117` (Lambda outside VPC): Directly mandated by SPEC C-1.
     - `CKV_AWS_272` (Lambda code signing): Reasonable tradeoff for CI-reviewed dev code.
     - `CKV_AWS_50` (X-Ray tracing): Deferred to M4; enabling now would require new IAM actions outside SPEC section 3.
     - `CKV_AWS_21` (S3 versioning on upload bucket, inline): Versioning without noncurrent expiration conflicts with C-7's 7-day deletion.
     - `CKV_AWS_116` (Lambda DLQ on `fp-api`, inline): Synchronous API Gateway invocation does not use Lambda DLQs.
---
## Author response (Claude) — one line per finding

IAM claims were checked against AWS's service reference (servicereference.us-east-1.amazonaws.com, read 2026-12-29).

| ID | Action | Evidence |
|----|--------|----------|
| R2-01 | rebutted | AWS lists `apigateway:Request/ApiName` on `/apis` and `apigateway:Resource/ApiName` on `/apis/*`. Confirmed live 2026-12-29: `accessanalyzer validate-policy` returned no findings and the CI role created `fp-api-dev` under this condition |
| R2-02 | fixed in part, exception recorded | Region pinned on all five statements. AWS docs do not say HTTP API routes, integrations or stages inherit the API's tags, so tag conditions could block every deploy. Exception written in SPEC section 3 row 9; the account holds only this project |
| R2-03 | fixed | Valid: the throttle does not see reused links. Route now needs IAM-signed requests (owner decision); tests `api`, smoke check "unsigned caller gets no link"; threat model T7 |
| R2-04 | fixed in part | Smoke test uses only Python and curl, nothing is installed next to the credentials. SHA pinning deferred to M4: the actions in the credentialed jobs come from GitHub, HashiCorp and AWS |
| R2-05 | rebutted | Critic saw only the diff. AddPermission, RemovePermission, GetPolicy, `s3:PutBucket*`/`GetBucket*`, DeleteBucketPolicy and the logs tag actions are already in `iam_apply.tf`. Destroy runs from the owner's laptop, so CI gets no DeleteObject |
| R2-06 | fixed | Test now checks the exact condition keys, the region and the full list of API Gateway write statements |
| R2-07 | fixed | Exact policy statements, lifecycle prefix and status, TLS policy, ownership, burst, route auth, source_arn and VPC are asserted. Both suggested mutations now fail the test |
| R2-08 | fixed | 60 s timeout, no retries on S3 errors; added key tampering, empty file, public read, unsigned call and plain-HTTP checks |
| R2-09 | fixed | CKV_AWS_115, CKV_AWS_173 and CKV2_AWS_62 are now skipped per resource only |
| R2-10 | fixed / rebutted | All four content types and `expires_in` tested, `main` checked in the job condition. `AWS_APPLY_ROLE_ARN` belongs to the `dev` environment, so a job-level `if` cannot see it |

Also added from the open questions: missing access logs (T9) and unchecked file content (T10) in the threat model.

## Owner decision
| ID | Decision | Note |
|----|----------|------|
| R2-03 | only signed AWS requests | 2026-12-29 |
