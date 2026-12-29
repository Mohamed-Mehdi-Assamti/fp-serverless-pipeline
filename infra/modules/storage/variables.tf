variable "project" {
  type = string
}

variable "env" {
  type = string
}

variable "account_id" {
  description = "Part of the bucket name, because bucket names are global."
  type        = string
}

variable "expire_days" {
  description = "Uploaded files are deleted after this many days (SPEC C-7)."
  type        = number
  default     = 7
}

variable "force_destroy" {
  description = "Let terraform destroy delete a bucket that still holds files. Only for throwaway environments (AC-9)."
  type        = bool
  default     = false
}
