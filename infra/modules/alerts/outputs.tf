output "alarm_arn" {
  value = aws_cloudwatch_metric_alarm.dead_letters.arn
}
