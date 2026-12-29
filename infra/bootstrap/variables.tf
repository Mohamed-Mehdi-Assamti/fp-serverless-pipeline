variable "project" {
  description = "Name prefix for every resource."
  type        = string
  default     = "fp"
}

variable "region" {
  description = "AWS region (SPEC Q-1)."
  type        = string
  default     = "eu-west-3"
}

variable "github_owner" {
  description = "GitHub user or org that owns the repo."
  type        = string
}

variable "github_owner_id" {
  description = "Numeric GitHub id of the owner (gh api users/<owner> --jq .id)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.github_owner_id))
    error_message = "github_owner_id must be the numeric id, not the name."
  }
}

variable "github_repo" {
  description = "GitHub repository name (without owner)."
  type        = string
}

variable "github_repo_id" {
  description = "Numeric GitHub id of the repo (gh api repos/<owner>/<repo> --jq .id). Create the repo first."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.github_repo_id))
    error_message = "github_repo_id must be the numeric id, not the name."
  }
}

variable "environments" {
  description = "GitHub environments allowed to assume the apply role."
  type        = list(string)
  default     = ["dev"]
}

variable "budget_limit_usd" {
  description = "Monthly AWS Budget limit in USD (SPEC section 4)."
  type        = number
  default     = 5
}

variable "budget_email" {
  description = "Email that receives budget alerts and alarm mails."
  type        = string
}
