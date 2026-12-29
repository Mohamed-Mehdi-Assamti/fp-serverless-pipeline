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
| T7 | Billing | DoS-by-cost: upload flood | API throttle (1 request/s, burst 5), size cap, links valid 5 minutes, 7-day expiry (C-7), budget alerts | `infra/envs/dev/tests`, budget email test |
| T8 | HTTP API | Spoofing: anonymous callers | accepted: accounts are a non-goal (SPEC section 1); callers get one write-only link and cannot list or read files | AC-3, AC-4 |
