# Dev environment composition. Modules are added milestone by milestone (SPEC section 7):
#   M2: module "queue" (SQS + DLQ) + module "worker" + module "results"
#   M3: module "alerts" (DLQ alarm, SNS)

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # Created by infra/bootstrap. CI may only create roles that carry it (SPEC section 3 row 10).
  boundary_arn = "arn:aws:iam::${local.account_id}:policy/${var.project}-workload-boundary"
}

module "storage" {
  source        = "../../modules/storage"
  project       = var.project
  env           = var.env
  account_id    = local.account_id
  force_destroy = true # dev files are throwaway, so destroy + apply works without manual steps (AC-9)
}

module "api" {
  source                   = "../../modules/api"
  project                  = var.project
  env                      = var.env
  region                   = var.region
  account_id               = local.account_id
  source_dir               = "${path.root}/../../../app/src"
  upload_bucket            = module.storage.bucket_name
  permissions_boundary_arn = local.boundary_arn
  log_retention_days       = var.log_retention_days
}
