variable "project" {
  type = string
}

variable "env" {
  type = string
}

variable "dead_letter_queue_name" {
  description = "Queue that must stay empty."
  type        = string
}

variable "alarm_email" {
  description = "Who gets the alarm mail."
  type        = string
  sensitive   = true
}
