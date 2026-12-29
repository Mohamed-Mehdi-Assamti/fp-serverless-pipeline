# Dev environment composition (SPEC section 2).

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # Created by infra/bootstrap. CI may only create roles that carry it (SPEC section 3 row 10).
  boundary_arn = "arn:aws:iam::${local.account_id}:policy/${var.project}-workload-boundary"

  # Also from infra/bootstrap: mails the owner.
  alerts_topic_arn = "arn:aws:sns:${var.region}:${local.account_id}:${var.project}-alerts"

  worker_timeout_seconds = 10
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
  results_table            = module.results.table_name
  permissions_boundary_arn = local.boundary_arn
  log_retention_days       = var.log_retention_days
}

module "queue" {
  source                     = "../../modules/queue"
  project                    = var.project
  env                        = var.env
  account_id                 = local.account_id
  upload_bucket              = module.storage.bucket_name
  visibility_timeout_seconds = 6 * local.worker_timeout_seconds
}

module "results" {
  source  = "../../modules/results"
  project = var.project
  env     = var.env
}

module "worker" {
  source                   = "../../modules/worker"
  project                  = var.project
  env                      = var.env
  region                   = var.region
  account_id               = local.account_id
  source_dir               = "${path.root}/../../../app/src"
  upload_bucket            = module.storage.bucket_name
  jobs_queue_arn           = module.queue.jobs_queue_arn
  jobs_queue_name          = module.queue.jobs_queue_name
  results_table            = module.results.table_name
  permissions_boundary_arn = local.boundary_arn
  log_retention_days       = var.log_retention_days
  timeout_seconds          = local.worker_timeout_seconds
}

module "alerts" {
  source                 = "../../modules/alerts"
  project                = var.project
  env                    = var.env
  jobs_queue_name        = module.queue.jobs_queue_name
  dead_letter_queue_name = module.queue.dead_letter_queue_name
  alerts_topic_arn       = local.alerts_topic_arn
}

module "dashboard" {
  source                 = "../../modules/dashboard"
  project                = var.project
  env                    = var.env
  region                 = var.region
  api_id                 = module.api.id
  jobs_queue_name        = module.queue.jobs_queue_name
  dead_letter_queue_name = module.queue.dead_letter_queue_name
  alarm_arns             = module.alerts.alarm_arns
}
