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

# Wired into modules from M1 (SPEC C-2).
# tflint-ignore: terraform_unused_declarations
variable "log_retention_days" {
  description = "SPEC C-2: 7 to 14 days, never infinite."
  type        = number
  default     = 14

  validation {
    condition     = var.log_retention_days >= 7 && var.log_retention_days <= 14
    error_message = "SPEC C-2: log retention must be between 7 and 14 days."
  }
}

# Wired into modules from M1 (SPEC section 3 row 10).
# tflint-ignore: terraform_unused_declarations
variable "workload_boundary_arn" {
  description = "Output workload_boundary_arn from infra/bootstrap. Every IAM role here must use it (SPEC section 3 row 10)."
  type        = string
  default     = ""
}
