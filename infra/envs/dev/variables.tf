variable "project" {
  type    = string
  default = "fp"
}

variable "env" {
  type    = string
  default = "dev"
}

variable "region" {
  type    = string
  default = "eu-west-3"
}

variable "log_retention_days" {
  description = "SPEC C-2: 7 to 14 days, never infinite."
  type        = number
  default     = 14

  validation {
    condition     = var.log_retention_days >= 7 && var.log_retention_days <= 14
    error_message = "SPEC C-2: log retention must be between 7 and 14 days."
  }
}
