# Dead-letter queue not empty -> alarm -> mail through the topic of infra/bootstrap (SPEC C-4).
# One mail when the queue stops being empty. More failures send no second mail until it was empty again.
resource "aws_cloudwatch_metric_alarm" "dead_letters" {
  alarm_name          = "${var.project}-jobs-dlq-not-empty-${var.env}"
  alarm_description   = "A file failed 3 times. What to do: docs/runbooks/dlq.md"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = var.dead_letter_queue_name }
  statistic           = "Maximum"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  period              = 60
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching" # SQS sends no numbers for a queue that is not used
  alarm_actions       = [var.alerts_topic_arn]
}

# A stopped worker sends nothing to the dead-letter queue: jobs would wait and vanish after 7 days without a word.
# Three normal tries take about 3 minutes, so 15 minutes means that nobody takes the jobs.
resource "aws_cloudwatch_metric_alarm" "stuck_jobs" {
  alarm_name          = "${var.project}-jobs-stuck-${var.env}"
  alarm_description   = "A job has waited 15 minutes. What to do: docs/runbooks/dlq.md, section 0"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateAgeOfOldestMessage"
  dimensions          = { QueueName = var.jobs_queue_name }
  statistic           = "Maximum"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 900
  period              = 60
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.alerts_topic_arn]
}
