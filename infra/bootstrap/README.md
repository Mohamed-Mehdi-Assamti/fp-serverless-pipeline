# infra/bootstrap — one-time setup (milestone M0)

Creates, once, from your laptop:

| Resource | Why |
|---|---|
| `fp-tfstate-<account>` S3 bucket | Remote state for `infra/envs/*`: versioned, encrypted, public access blocked, TLS-only, S3 native locking (SPEC C-6) |
| GitHub OIDC identity provider | CI gets short-lived credentials, no stored keys (SPEC C-5) |
| `fp-gha-plan` role | Read-only, no access to app data; assumable only by pull-request jobs of your repo |
| `fp-gha-apply-<env>` roles | One per environment, scoped to `fp-*-<env>` resources; assumable only from that GitHub environment |
| `fp-workload-boundary` policy | Every role CI creates must carry it, so CI cannot create an admin role |
| `fp-alerts` SNS topic | Mails you when a file fails for good (SPEC C-4). **Click the link in the confirmation mail**, or no alarm mail arrives |
| `fp-monthly` budget | Email at 50 % / 80 % / 100 % actual and 100 % forecast, counted before credits |

## Run it

Create the GitHub repo first: the trust policies need its numeric id (GitHub puts immutable ids in the
OIDC subject of every repo created after 2026-07-15).

Needs an AWS profile on your laptop with admin rights **for this one-time step only**
(`aws login` signs in through the browser; never create access keys).

```bash
cd infra/bootstrap
cp terraform.tfvars.example terraform.tfvars   # fill in
terraform init
terraform plan -out bootstrap.plan
terraform apply bootstrap.plan
terraform output
```

Then:
1. Write `infra/envs/dev/backend.hcl` from `backend.hcl.example` using the `state_bucket` output.
2. In GitHub: repo variable `AWS_PLAN_ROLE_ARN`, environment `dev` with variable `AWS_APPLY_ROLE_ARN`
   from the `apply_role_arns` output
   (add yourself as required reviewer on that environment).
3. Back up `terraform.tfstate` from this folder after every apply. It is git-ignored:
   `aws s3 cp terraform.tfstate s3://<state_bucket>/bootstrap/terraform.tfstate`
