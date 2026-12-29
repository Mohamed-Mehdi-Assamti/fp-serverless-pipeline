# Alarm mails to the owner (SPEC C-4). Lives here, not in the environments, for two reasons: the address must be
# confirmed by a click, which destroy + apply of an environment would undo (AC-9), and it must stay out of CI,
# whose plans are posted publicly.
resource "aws_sns_topic" "alerts" {
  #checkov:skip=CKV_AWS_26:Alarms can only publish to an encrypted topic with a paid customer key. The mail holds no file data.
  name = "${var.project}-alerts"
}

resource "aws_sns_topic_policy" "alerts" {
  arn = aws_sns_topic.alerts.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "OnlyOurAlarms"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.alerts.arn
        Condition = {
          ArnLike      = { "aws:SourceArn" = "arn:aws:cloudwatch:${var.region}:${local.acct}:alarm:${var.project}-*" }
          StringEquals = { "aws:SourceAccount" = local.acct }
        }
      },
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.alerts.arn
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      }
    ]
  })
}

# AWS sends a confirmation mail first. No alarm mail arrives until its link is clicked.
resource "aws_sns_topic_subscription" "owner" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.budget_email
}
