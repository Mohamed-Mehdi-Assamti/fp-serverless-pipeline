# Runbook — DLQ alarm (`fp-jobs-dlq-<env>` has messages)

Trigger: CloudWatch alarm `fp-jobs-dlq-<env>-not-empty` (SPEC C-4). Filled in at M3; skeleton now.

## 1. Look (do not redrive yet)
```bash
Q=$(aws sqs get-queue-url --queue-name fp-jobs-dlq-dev --query QueueUrl --output text)
aws sqs get-queue-attributes --queue-url "$Q" --attribute-names ApproximateNumberOfMessages
aws sqs receive-message --queue-url "$Q" --max-number-of-messages 5 --visibility-timeout 30 \
  --attribute-names All --message-attribute-names All
```
Read the S3 key from each message, then the worker logs for that key:
```bash
aws logs tail /aws/lambda/fp-worker-dev --since 1h --filter-pattern '"<object-key>"'
```

## 2. Classify
| Cause | Action |
|---|---|
| Bad input (wrong type, too large, corrupt) | Leave in DLQ until retention expires, or delete the message; record key + reason |
| Bug in worker | Fix, deploy, then redrive (step 3) |
| Transient (throttling, timeout) | Redrive (step 3) |

## 3. Redrive (after the cause is fixed)
```bash
aws sqs start-message-move-task --source-arn <dlq-arn> --destination-arn <fp-jobs-dev-arn>
aws sqs list-message-move-tasks --source-arn <dlq-arn>
```
Confirm: results table shows `DONE` for the keys (AC-7), DLQ count returns to 0, alarm returns to OK.

## 4. Record
Add a line to `docs/incidents.md`: date, keys, cause, fix commit.
