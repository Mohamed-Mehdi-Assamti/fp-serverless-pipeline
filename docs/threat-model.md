# Threat model (STRIDE) — draft

Owner fills this in during M1; the Critic attacks it for missing threats each milestone.

| # | Component / flow | Threat (STRIDE) | Mitigation | Test / evidence |
|---|---|---|---|---|
| T1 | Presigned POST | Tampering: oversized or wrong-type upload | POST policy `content-length-range` + Content-Type (C-3) | AC-4 |
| T2 | Presigned POST | Elevation: key outside `incoming/` | policy `starts-with $key incoming/`; worker re-checks (`fp.limits`) | unit test `bad_key` |
| T3 | S3 -> SQS | Spoofing: other source sends to queue | queue policy with `aws:SourceArn` = upload bucket (IAM row 7) | Access Analyzer |
| T4 | Worker | DoS: poison message loops | maxReceiveCount 3 -> DLQ, alarm (C-4). AC-6 wants bad files there too, so each one costs 3 runs and will raise the alarm: accepted for dev, only signed callers can upload | AC-6 |
| T5 | CI | Elevation: CI creates admin role | permissions boundary + deny on CI roles (IAM rows 9-10) | `infra/bootstrap/tests/iam.tftest.hcl`, Access Analyzer |
| T6 | Repo | Information disclosure: leaked keys | OIDC only (C-5), gitleaks in CI | CI security job |
| T7 | Billing | DoS-by-cost: upload flood. A presigned POST can be reused until it expires, and the API throttle does not see that | only signed callers get a link, valid 5 minutes; throttle (1 request/s, burst 5), size cap, 7-day expiry (C-7). Budget alerts warn but do not stop spending | `scripts/smoke_upload.py`, budget email test |
| T8 | HTTP API | Spoofing: anonymous callers | IAM authorization on the route: requests must be signed with AWS credentials of this account | `scripts/smoke_upload.py` |
| T9 | HTTP API | Repudiation: no access logs, so refused or throttled requests are only visible as metric counts, without caller IP | accepted for dev: access logs need account-wide log-delivery permissions for CI | none |
| T10 | Uploaded file | Tampering: content does not match the declared type (S3 checks the label, not the bytes) | the worker checks the real bytes and marks the upload FAILED (`fp.file_details`). It reads headers only, so a valid header with bad content after it still passes. Files are never executed or served | `app/tests/test_worker.py`, `scripts/check_pipeline.py` |
| T11 | Results table, logs | Information disclosure: file content leaks | only size, fingerprint and basic facts are stored, never content | `app/tests/test_worker.py` |
| T17 | Traces | Information disclosure: file content in X-Ray | a step sends its name, times and the upload id. Lambda adds its own run data, and the error text if a function crashes. The worker catches its errors, and no error text holds file content | `app/tests/test_tracing.py` |
| T12 | Results table | Tampering: a link reused for a second file, or late messages, let an old result replace a newer one | the item keeps the upload time and only an equal or newer upload may replace it | `app/tests/test_worker.py` |
| T13 | Read API | Information disclosure: someone reads other people's results | only signed AWS callers of this account, and the answer holds facts about a file, never its content. Every signed caller can read every result: accepted, user accounts are a non-goal (SPEC section 1) | `scripts/smoke_upload.py`, `scripts/check_pipeline.py` |
| T14 | Alarm mail | Information disclosure: the owner's address appears in the public repository or in a plan comment | topic and address are set up in `infra/bootstrap` from the laptop. CI never sees them | `infra/bootstrap/alerts.tf` |
| T15 | Alarm | Repudiation: a failure goes unnoticed because the alarm is already on | the runbook says to empty the queue after each incident. A worker that stopped is caught by a second alarm on waiting time | `docs/runbooks/dlq.md` |
| T16 | Alert topic | Spoofing: something else sends mails through it | topic policy: only alarms named `fp-*` of this account | `infra/bootstrap/tests/iam.tftest.hcl` |
