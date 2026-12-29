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

variable "dead_letter_queue_name" {
  type = string
}

variable "alarm_arns" {
  description = "Alarms shown at the top of the page."
  type        = list(string)
}
