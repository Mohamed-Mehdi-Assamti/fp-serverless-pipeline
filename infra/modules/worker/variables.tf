variable "project" {
  type = string
}

variable "env" {
  type = string
}

variable "region" {
  type = string
}

variable "account_id" {
  type = string
}

variable "source_dir" {
  description = "Folder that becomes the Lambda zip (app/src)."
  type        = string
}

variable "upload_bucket" {
  type = string
}

variable "jobs_queue_arn" {
  type = string
}

variable "jobs_queue_name" {
  type = string
}

variable "results_table" {
  type = string
}

variable "permissions_boundary_arn" {
  description = "Required on every role CI creates (SPEC section 3 row 10)."
  type        = string
}

variable "log_retention_days" {
  description = "SPEC C-2."
  type        = number
}

variable "timeout_seconds" {
  type = number
}
