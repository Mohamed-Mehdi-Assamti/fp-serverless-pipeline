# One page that answers: does it work, is it fast, is anything stuck? (SPEC M4)
locals {
  worker = ["AWS/Lambda", "FunctionName", "${var.project}-worker-${var.env}"]
  api    = ["AWS/ApiGateway", "ApiId", var.api_id]
  jobs   = ["AWS/SQS", "QueueName", var.jobs_queue_name]
  failed = ["AWS/SQS", "QueueName", var.dead_letter_queue_name]

  charts = [
    { title = "API: requests and errors", stat = "Sum", lines = [["Count", local.api], ["4xx", local.api], ["5xx", local.api]] },
    { title = "API: answer time in ms (slowest 5 %)", stat = "p95", lines = [["Latency", local.api]] },
    { title = "Jobs waiting, and failed jobs", stat = "Maximum", lines = [["ApproximateNumberOfMessagesVisible", local.jobs], ["ApproximateNumberOfMessagesVisible", local.failed]] },
    { title = "Oldest waiting job in seconds", stat = "Maximum", lines = [["ApproximateAgeOfOldestMessage", local.jobs]] },
    { title = "Worker: runs, crashes, refused runs", stat = "Sum", lines = [["Invocations", local.worker], ["Errors", local.worker], ["Throttles", local.worker]] },
    { title = "Worker: run time in ms (slowest 5 %)", stat = "p95", lines = [["Duration", local.worker]] },
  ]
}

resource "aws_cloudwatch_dashboard" "pipeline" {
  dashboard_name = "${var.project}-pipeline-${var.env}"
  dashboard_body = jsonencode({
    widgets = concat(
      [{
        type       = "alarm"
        x          = 0
        y          = 0
        width      = 24
        height     = 2
        properties = { title = "Failed files, stuck jobs", alarms = var.alarm_arns }
      }],
      [for index, chart in local.charts : {
        type   = "metric"
        x      = index % 2 * 12
        y      = 2 + floor(index / 2) * 6
        width  = 12
        height = 6
        properties = {
          title  = chart.title
          region = var.region
          stat   = chart.stat
          period = 60
          # CloudWatch wants [namespace, metric, dimension name, dimension value].
          metrics = [for line in chart.lines : [line[1][0], line[0], line[1][1], line[1][2]]]
        }
      }]
    )
  })
}
