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

variable "github_repo" {
  description = "GitHub repository name (without owner)."
  type        = string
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
  description = "Email that receives budget alerts."
  type        = string
}
