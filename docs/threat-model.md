# Threat model (STRIDE) — draft

Owner fills this in during M1; the Critic attacks it for missing threats each milestone.

| # | Component / flow | Threat (STRIDE) | Mitigation | Test / evidence |
|---|---|---|---|---|
| T1 | Presigned POST | Tampering: oversized or wrong-type upload | POST policy `content-length-range` + Content-Type (C-3) | AC-4 |
| T2 | Presigned POST | Elevation: key outside `incoming/` | policy `starts-with $key incoming/`; worker re-checks (`fp.limits`) | unit test `bad_key` |
| T3 | S3 -> SQS | Spoofing: other source sends to queue | queue policy with `aws:SourceArn` = upload bucket (IAM row 7) | Access Analyzer |
| T4 | Worker | DoS: poison message loops | maxReceiveCount 3 -> DLQ, alarm (C-4) | AC-6 |
| T5 | CI | Elevation: CI creates admin role | permissions boundary + deny on CI roles (IAM rows 9-10) | `infra/bootstrap/tests/iam.tftest.hcl`, Access Analyzer |
| T6 | Repo | Information disclosure: leaked keys | OIDC only (C-5), gitleaks in CI | CI security job |
| T7 | Billing | DoS-by-cost: upload flood. A presigned POST can be reused until it expires, and the API throttle does not see that | only signed callers get a link, valid 5 minutes; throttle (1 request/s, burst 5), size cap, 7-day expiry (C-7). Budget alerts warn but do not stop spending | `scripts/smoke_upload.py`, budget email test |
| T8 | HTTP API | Spoofing: anonymous callers | IAM authorization on the route: requests must be signed with AWS credentials of this account | `scripts/smoke_upload.py` |
| T9 | HTTP API | Repudiation: no access logs, so refused or throttled requests are only visible as metric counts, without caller IP | accepted for dev: access logs need account-wide log-delivery permissions for CI | none |
| T10 | Uploaded file | Tampering: content does not match the declared type (S3 checks the label, not the bytes) | bucket is private; the M2 worker must check the real content | M2 |
