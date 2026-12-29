# SPEC — Serverless File-Processing Pipeline ("fp")

> Single source of truth. **Only the project owner edits this file.** Models propose changes in
> `handoff/`; the owner accepts them here. Section numbers are stable: packets quote them by number.

Status: DRAFT v0.1 · Owner: Mohamed Mehdi · Last edited: 2026-12-29

---

## 0. Pre-flight (owner, before creating any cloud account)

- [ ] Read the current AWS Free plan / Free Tier terms on aws.amazon.com/free and note the date checked here: `____`
- [ ] If a university student, compare Azure for Students terms. Decision + date: `____`
- [ ] Check the current USD/MAD rate and record it: `1 USD = ____ MAD on ____`
- [ ] Budget cap: **1500 MAD total** for everything external (cloud, domain, tools). Running total: `____ MAD`

No figure from a chat transcript counts until it is re-checked and written here.

## 1. Goal and non-goals

**Goal.** A user uploads a file through a presigned URL; the file is validated and processed
asynchronously; results are stored and readable through an API; failures are visible, alarmed and
recoverable. Everything is created by Terraform and deployed by CI with no long-lived AWS keys.

**Non-goals.** Multi-region, user accounts/auth UI, a frontend beyond a minimal demo page, anything
that needs a VPC, NAT Gateway or always-on compute.

## 2. Architecture

```
client --(1) signed POST /uploads--> API (HTTP API + Lambda "fp-api")
   ^        returns presigned POST (policy: size range + content-type)
   |
   +--(2) POST file--> S3 "fp-uploads-<acct>-dev"
                          | ObjectCreated
                          v
                    SQS "fp-jobs-dev" --(maxReceiveCount=3)--> SQS DLQ "fp-jobs-dlq-dev"
                          |                                        |
                          v                                        v
                    Lambda "fp-worker-dev"                CloudWatch alarm (>0) -> SNS email
                          |
                          v
                    DynamoDB "fp-results-dev"  <--(3) GET /uploads/{id}-- API
```

Naming: every resource starts with `fp-` and ends with the env (`-dev`, `-prod`). S3 bucket names
also carry the account id because bucket names are global.

## 3. IAM matrix

Every row is one principal → actions → exact resources. The Critic checks code against this table.
A permission that is not in this table is a finding.

| # | Principal | Allowed actions | Resources |
|---|-----------|-----------------|-----------|
| 1 | Lambda role `fp-api-<env>` | s3:PutObject (presign only) | `arn:aws:s3:::fp-uploads-<acct>-<env>/incoming/*` |
| 2 | Lambda role `fp-worker-<env>` | s3:GetObject | `arn:aws:s3:::fp-uploads-<acct>-<env>/incoming/*` |
| 3 | Lambda role `fp-worker-<env>` | dynamodb:PutItem, dynamodb:GetItem | table `fp-results-<env>` only |
| 4 | Lambda roles `fp-*-<env>` | logs:CreateLogStream, logs:PutLogEvents | own log group `/aws/lambda/<function>` only |
| 5 | Lambda role `fp-worker-<env>` | sqs:ReceiveMessage, sqs:DeleteMessage, sqs:GetQueueAttributes, sqs:ChangeMessageVisibility | queue `fp-jobs-<env>` only |
| 6 | Lambda role `fp-api-<env>` | dynamodb:GetItem | table `fp-results-<env>` only |
| 7 | S3 bucket notification | sqs:SendMessage (queue policy, condition aws:SourceArn = upload bucket) | queue `fp-jobs-<env>` |
| 8 | GitHub OIDC role `fp-gha-plan` | ReadOnlyAccess minus app data (uploads, table items, messages, log lines) + state object read + lock-file write | state bucket; trust: `repo:<owner>@<owner-id>/<repo>@<repo-id>:pull_request` |
| 9 | GitHub OIDC roles `fp-gha-apply-<env>` | create/update/delete of `fp-*-<env>` resources, no app data (see `infra/bootstrap/iam_apply.tf`); execute-api:Invoke on `POST /uploads` for the smoke test | `fp-*-<env>` only (exception: API Gateway routes, integrations, stages and tags are limited by region and path, IAM has no name condition for them; Lambda event source mappings have random ids, so they are limited by function name and their tags by account only); trust: `repo:<owner>@<owner-id>/<repo>@<repo-id>:environment:<env>` |
| 10 | Any role created by `fp-gha-apply-<env>` | must carry permissions boundary `fp-workload-boundary` and path `/fp-workloads/` | enforced by IAM condition and resource path |
| 11 | Lambda roles `fp-*-<env>` | xray:PutTraceSegments, xray:PutTelemetryRecords | `*`, only in the project region (IAM has no resource for these actions) |

## 4. Cost ceiling

- Dev target: **< 5 USD / month**, ideally 0 inside Free plan credits.
- AWS Budget created in bootstrap; alerts at 50 % and 100 % of the monthly limit (email).
- Infracost (or a manual estimate) attached to any PR that adds a billable resource.

## 5. Constraints

- **C-1** No NAT Gateway. Lambda runs outside a VPC unless a later milestone requires it (needs an ADR).
- **C-2** Every CloudWatch Log Group sets `retention_in_days` between 7 and 14. Never infinite.
- **C-3** Uploads only via presigned S3 **POST** (not PUT: only a POST policy can enforce a size range),
  with a file-size cap (`content-length-range`, default 10 MB)
  and a content-type allowlist (default: `image/png`, `image/jpeg`, `application/pdf`, `text/csv`).
- **C-4** CloudWatch alarm when DLQ `ApproximateNumberOfMessagesVisible > 0`, notifying SNS email;
  inspection/redrive runbook at `docs/runbooks/dlq.md`.
- **C-5** No long-lived AWS access keys anywhere (repo, CI secrets, laptop profiles for CI). CI uses OIDC.
- **C-6** Terraform remote state in an encrypted, versioned S3 bucket with state locking
  (S3 native lock file, `use_lockfile = true`). Bootstrap state stays local and git-ignored.
- **C-7** Upload bucket: all public access blocked, default encryption on, objects under `incoming/`
  expire after 7 days in dev.
- **C-8** Everything is reproducible: `terraform destroy` then `terraform apply` restores a working env.

## 6. Acceptance criteria

- **AC-1** `make lint test scan` passes locally and in CI with zero unsuppressed findings.
- **AC-2** Every IAM policy passes `aws accessanalyzer validate-policy` with zero findings of type ERROR or SECURITY_WARNING.
  One accepted exception (owner, 2026-12-29): `apigateway:TagResource`. The analyzer calls it unknown, but AWS refuses to
  create our tagged API stage without it (first deploy, 2026-12-29).
- **AC-3** Upload bucket blocks all public access and has default encryption.
- **AC-4** A presigned POST rejects a file larger than the cap and a content type outside the allowlist.
- **AC-5** A valid upload produces a `DONE` record in `fp-results-<env>` within 30 s.
- **AC-6** A malformed file lands in the DLQ within 3 receives, and the DLQ alarm fires.
- **AC-7** The DLQ runbook redrives a fixed message to `DONE` end to end.
- **AC-8** A PR shows a `terraform plan` comment produced through the OIDC plan role.
- **AC-9** `terraform destroy` then `terraform apply` on dev succeeds with no manual steps.

## 7. Milestones

| ID | Scope | Exit criteria |
|----|-------|---------------|
| M0 | `infra/bootstrap`: state bucket, OIDC provider, plan/apply roles, boundary, budget | applied once from laptop; AC-8 on an empty PR |
| M1 | Upload bucket + presign API (`fp-api`) | AC-3, AC-4 |
| M2 | SQS + DLQ + worker + results table | AC-5, AC-6 |
| M3 | Read API + DLQ alarm + runbook | AC-7, C-4 |
| M4 | Observability (tracing, dashboard), cost report | AC-1, AC-2 green on full stack |
| M5 | README, architecture diagram, demo video, teardown/rebuild proof | AC-9 |

## 8. Open questions

- Q-1 Region: decided 2026-12-23, `eu-west-3` (Paris).
- Q-2 M1 front door: decided 2026-12-23, API Gateway HTTP API (see ADR 0004).
- Q-3 Processing step for M2: decided 2026-12-29, check the real file type, then store checksum + metadata. No thumbnails.
