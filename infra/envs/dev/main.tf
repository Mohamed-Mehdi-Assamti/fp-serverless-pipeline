# Dev environment composition. Modules are added milestone by milestone (SPEC section 7):
#   M1: module "storage" (upload bucket) + module "api" (presign)
#   M2: module "queue" (SQS + DLQ) + module "worker" + module "results"
#   M3: module "alerts" (DLQ alarm, SNS)
# Empty on purpose: `terraform validate` and CI gates run green before M1 starts.

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
}
