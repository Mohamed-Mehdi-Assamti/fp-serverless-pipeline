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

variable "alerts_topic_arn" {
  description = "SNS topic from infra/bootstrap that mails the owner."
  type        = string
}
