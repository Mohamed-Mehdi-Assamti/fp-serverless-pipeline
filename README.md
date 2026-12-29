# fp — Serverless file-processing pipeline on AWS

Upload a file through a presigned POST, process it asynchronously (S3 → SQS → Lambda → DynamoDB),
read the result through an API. Failures go to a dead-letter queue with an alarm and a runbook.
All infrastructure is Terraform; CI deploys through GitHub OIDC with no stored AWS keys.

> Status: **M0 done** (AWS bootstrap, OIDC). **M1 to M3 live in dev** (signed API, queue, worker, results, failure alarm, retry runbook). M4 (dashboard, tracing) is in review. See `SPEC.md` section 7 for milestones.

## Repository map

| Path | What it is |
|---|---|
| `SPEC.md` | Single source of truth: goals, IAM matrix, constraints, acceptance criteria. Owner-edited only. |
| `infra/bootstrap/` | One-time setup: state bucket, GitHub OIDC, plan/apply roles, permissions boundary, budget |
| `infra/envs/dev/` | Dev environment; modules added per milestone |
| `infra/modules/` | Reusable modules (planned list inside) |
| `app/` | Lambda code and tests |
| `handoff/` | Author/Critic review rounds: packets sent, reviews received, decisions |
| `docs/adr/` | Architecture decision records |
| `docs/threat-model.md`, `docs/runbooks/` | Security model and operations |
| `.github/workflows/ci.yml` | CI gates: fmt, tflint, ruff, validate, checkov, gitleaks, pytest, plan; deploy to dev after a merge and approval |

## How this repo is built (two-model workflow)

- **Author (Claude)** writes infrastructure, code and tests.
- **Critic (Gemini)** reviews each change in a fresh chat against `SPEC.md`: IAM, security, cost, edge cases.
- **Owner** runs the tools, decides disagreements, merges. Tools settle facts; the owner settles opinions.
- Packets contain only the SPEC excerpt, raw diff, raw plan/scanner output and bare questions
  (`make packet`). Every round is kept in `handoff/Rn/`.

## Local setup

Tools: Terraform ≥ 1.10, tflint, Python 3.12, AWS CLI v2, gitleaks, make (Git Bash or WSL on Windows).

```bash
python -m venv .venv && source .venv/bin/activate   # Windows Git Bash: source .venv/Scripts/activate
pip install -r requirements-dev.txt
make check        # lint + validate + test + scan
```

Then follow `infra/bootstrap/README.md`.
