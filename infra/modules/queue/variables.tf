variable "project" {
  type = string
}

variable "env" {
  type = string
}

variable "account_id" {
  type = string
}

variable "upload_bucket" {
  description = "Name of the bucket whose new files become jobs."
  type        = string
}

variable "visibility_timeout_seconds" {
  description = "How long a job stays hidden while a worker has it. AWS advises at least 6 times the worker timeout."
  type        = number
}
