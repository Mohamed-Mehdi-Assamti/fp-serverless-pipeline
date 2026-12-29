# infra/modules

One folder per module, added at the milestone that needs it (SPEC section 7).
Every module that creates an IAM role takes `permissions_boundary_arn` and sets it on the role,
plus `path = "/fp-workloads/"`. CI may not create roles without both.
Every resource name ends in `-<env>`: the apply role only covers `fp-*-<env>`.
Every module that creates a log group takes `log_retention_days` (SPEC C-2).

| Module | Milestone | Creates |
|---|---|---|
| `storage` | M1 | upload bucket (public access block, encryption, `incoming/` 7-day expiry, TLS-only) |
| `api` | M1/M3 | HTTP API with throttling, `fp-api` Lambda (presigned POST; read in M3), its role and log group |
| `queue` | M2 | `fp-jobs` + DLQ (maxReceiveCount 3), queue policy for S3 notifications |
| `worker` | M2 | `fp-worker` Lambda, event source mapping, role, log group |
| `results` | M2 | `fp-results` DynamoDB table (on-demand) |
| `dashboard` | M4 | CloudWatch dashboard for API, queue, worker and alarm |
| `alerts` | M3 | DLQ alarm (> 0) and stuck-job alarm (waiting over 15 minutes), mail through the topic of `infra/bootstrap` |
