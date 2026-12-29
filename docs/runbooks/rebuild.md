# Runbook: delete the dev environment and build it again

Proves that the code alone can rebuild everything (SPEC C-8, AC-9). Also the way to stop all running parts.

**This deletes for good:** uploaded files, results, waiting jobs, logs, the dashboard and the alarms of `dev`.
**It keeps:** the state bucket, the CI roles, the budget and the confirmed alarm mail address (`infra/bootstrap`).
The API gets a new address.

Needs the owner's AWS login (`export AWS_PROFILE=fp`).

## 1. Delete, from the laptop
```bash
terraform -chdir=infra/envs/dev init -input=false -backend-config=backend.hcl
terraform -chdir=infra/envs/dev destroy
```
Read the list, then type `yes`. It ends with `Destroy complete!`. This must print nothing:
```bash
terraform -chdir=infra/envs/dev state list
```

## 2. Build again, from CI
GitHub > Actions > newest run on `main` > **Re-run all jobs**, then approve the deployment to `dev`.
It creates everything from nothing and tests the live API.

If S3 says `OperationAborted`, the bucket name is not free yet: wait a few minutes and re-run the failed job.

## 3. Check
```bash
python scripts/check_pipeline.py
python scripts/check_policies.py
```
