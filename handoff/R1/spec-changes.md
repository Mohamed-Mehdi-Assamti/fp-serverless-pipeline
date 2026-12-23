# Proposed SPEC.md changes from round R1 (owner accepts or edits)

Section 3, replace rows 8-10 with:

| 8 | GitHub OIDC role `fp-gha-plan` | ReadOnlyAccess minus app data (uploads, table items, messages, log lines) + state object read + lock-file write | state bucket; trust: `repo:<owner>@<owner-id>/<repo>@<repo-id>:pull_request` |
| 9 | GitHub OIDC roles `fp-gha-apply-<env>` | create/update/delete of `fp-*-<env>` resources, no app data (see `infra/bootstrap/iam_apply.tf`) | `fp-*-<env>` only; trust: `repo:<owner>@<owner-id>/<repo>@<repo-id>:environment:<env>` |
| 10 | Any role created by `fp-gha-apply-<env>` | must carry permissions boundary `fp-workload-boundary` and path `/fp-workloads/` | enforced by IAM condition and resource path |

Section 8, Q-1: decided, `eu-west-3` (Paris).
