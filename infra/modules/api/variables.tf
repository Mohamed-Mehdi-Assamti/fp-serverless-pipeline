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
  description = "Name of the bucket that presigned POSTs write to."
  type        = string
}

variable "results_table" {
  description = "Name of the table that GET /uploads/{id} reads."
  type        = string
}

variable "permissions_boundary_arn" {
  description = "Required on every role CI creates (SPEC section 3 row 10)."
  type        = string
}

variable "log_retention_days" {
  description = "SPEC C-2."
  type        = number
}

variable "requests_per_second" {
  description = "Steady request limit for the whole API."
  type        = number
  default     = 1
}

variable "request_burst" {
  description = "Short burst allowed above the steady limit."
  type        = number
  default     = 5
}
