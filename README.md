# fp: a serverless file-processing pipeline on AWS

[![ci](https://github.com/Mohamed-Mehdi-Assamti/fp-serverless-pipeline/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Mohamed-Mehdi-Assamti/fp-serverless-pipeline/actions/workflows/ci.yml)

Upload an image, PDF or CSV. The pipeline checks that the file really is what it claims to be and stores its details
and fingerprint, and you read the result through an API. A file that keeps failing is set aside, raises an alarm and
can be run again.

Everything is Terraform. GitHub Actions deploys it without any stored AWS key. It costs close to nothing when idle.

```mermaid
flowchart LR
    client([Client])
    subgraph aws [AWS, eu-west-3]
        api[HTTP API + Lambda<br/>fp-api]
        bucket[(S3 bucket<br/>files expire after 7 days)]
        jobs[[SQS queue]]
        worker[Lambda<br/>fp-worker]
        results[(DynamoDB<br/>results)]
        failed[[Dead-letter queue]]
        alarm[CloudWatch alarm]
    end
    owner([Owner])

    client -- "1. signed request for an upload link" --> api
    client -- "2. upload the file" --> bucket
    bucket -- "new file" --> jobs --> worker
    worker -- "read and check" --> bucket
    worker -- "DONE or FAILED" --> results
    client -- "3. ask for the result" --> api
    api --> results
    jobs -- "after 3 failed tries" --> failed --> alarm -- email --> owner
    failed -. "run again" .-> jobs
```

![CloudWatch dashboard with alarms, API and queue charts](docs/images/dashboard.png)

## What it shows

| Topic | How | Where |
|---|---|---|
| Least privilege | Each function may do only what the table in the spec lists. Tests compare the real policies with it | [SPEC.md](SPEC.md) section 3, [tests](infra/envs/dev/tests/dev.tftest.hcl) |
| No stored keys | CI signs in to AWS through OIDC: read-only for pull requests, write access only after approval | [oidc.tf](infra/bootstrap/oidc.tf) |
| CI cannot make itself admin | Every role it creates must carry a permissions boundary | [iam_apply.tf](infra/bootstrap/iam_apply.tf) |
| Untrusted uploads | Size and type are enforced by S3, then the worker checks the real bytes | [file_details.py](app/src/fp/file_details.py) |
| Failure handling | Retries, dead-letter queue, two alarms, a runbook that is tested live | [dlq.md](docs/runbooks/dlq.md) |
| Repeated or late messages | A conditional write keeps the newest result | [worker.py](app/src/fp/worker.py) |
| Observability | Dashboard, and X-Ray traces that can be searched by upload id | [ADR 0005](docs/adr/0005-tracing-without-sdk.md) |
| Cost control | Limits on requests and workers, budget emails, an estimate with a worst case | [cost.md](docs/cost.md) |

## Proof

`SPEC.md` section 6 lists the acceptance criteria. All were checked on the live system on 2026-12-29.

| Criterion | Result | Check it with |
|---|---|---|
| AC-1 all local and CI checks pass | 73 Python tests, 12 Terraform test runs, 130 security checks | `make check` |
| AC-2 IAM policies pass AWS Access Analyzer | pass, with one exception written in the spec | `scripts/check_policies.py` |
| AC-3, AC-4 private bucket, bad uploads refused | pass after every deploy | `scripts/smoke_upload.py` |
| AC-5 a file is processed within 30 s | 2 s | `scripts/check_pipeline.py` |
| AC-6, AC-7 failure, alarm mail, run again | set aside after 196 s, alarm 132 s later, then DONE | `scripts/check_pipeline.py` |
| AC-8 every pull request shows its plan | [example](https://github.com/Mohamed-Mehdi-Assamti/fp-serverless-pipeline/pull/6) | open a pull request |
| AC-9 delete everything and build it again | rebuilt by CI in [4 minutes](https://github.com/Mohamed-Mehdi-Assamti/fp-serverless-pipeline/actions/runs/52613171033), then all live checks passed again | [rebuild.md](docs/runbooks/rebuild.md) |

## Known limits

- One environment (`dev`) in one region. No website: callers need AWS credentials of the account.
- The worker checks file headers, not the whole file, and does not scan for viruses.
- Budget emails warn, they do not stop spending.

## How it was built

Two AI models and one owner. Claude wrote the code and tests, Gemini reviewed each milestone in a fresh chat against the
spec, and the owner made the decisions, ran the tools and approved every deployment. Each finding was fixed or rejected
with evidence. All rounds are in [`handoff/`](handoff/), the main decisions in [`docs/adr/`](docs/adr/), the threats in
[`docs/threat-model.md`](docs/threat-model.md).

## Run it

Tools: Terraform 1.10 or newer, tflint, Python 3.12, AWS CLI v2, gitleaks, make (on Windows use WSL).

```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
make check        # lint, validate, test, scan: needs no AWS account
```

To deploy your own copy, follow [`infra/bootstrap/README.md`](infra/bootstrap/README.md). Then try it:

```bash
AWS_PROFILE=fp python scripts/upload.py photo.png
```

| Path | What it is |
|---|---|
| `app/` | Code and tests of the two Lambda functions |
| `infra/bootstrap/` | One-time setup from the laptop: state bucket, CI roles, budget, alarm mail |
| `infra/envs/dev/`, `infra/modules/` | The environment and its building blocks |
| `scripts/` | Live checks, cost report, upload demo |
| `docs/` | Decisions, threat model, cost, runbooks |
