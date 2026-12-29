output "jobs_queue_arn" {
  value = aws_sqs_queue.jobs.arn
}

output "jobs_queue_name" {
  value = aws_sqs_queue.jobs.name
}

output "dead_letter_queue_name" {
  value = aws_sqs_queue.dead_letters.name
}
