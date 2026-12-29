output "jobs_queue_arn" {
  value = aws_sqs_queue.jobs.arn
}

output "jobs_queue_name" {
  value = aws_sqs_queue.jobs.name
}
