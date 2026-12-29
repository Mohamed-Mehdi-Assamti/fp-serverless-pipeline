output "alarm_arns" {
  value = [aws_cloudwatch_metric_alarm.dead_letters.arn, aws_cloudwatch_metric_alarm.stuck_jobs.arn]
}
