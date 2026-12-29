variable "project" {
  type = string
}

variable "env" {
  type = string
}

variable "region" {
  type = string
}

variable "api_id" {
  type = string
}

variable "jobs_queue_name" {
  type = string
}

variable "alarm_arn" {
  description = "Alarm shown at the top of the page."
  type        = string
}
