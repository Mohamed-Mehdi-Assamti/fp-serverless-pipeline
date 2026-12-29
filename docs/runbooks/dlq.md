# Runbook: files that failed 3 times

Trigger: mail from the alarm `fp-jobs-dlq-not-empty-dev` (SPEC C-4). A file failed 3 times and its job now waits
in the dead-letter queue `fp-jobs-dlq-dev`. Nothing is urgent: other files keep being processed.

**Deadline: 7 days after the upload.** Then the file is deleted (SPEC C-7) and the job cannot run again.
You get one mail when the queue stops being empty. Later failures send no new mail until it was empty again.

Needs the owner's AWS login (`export AWS_PROFILE=fp`).

## 1. Look
```bash
Q=$(aws sqs get-queue-url --queue-name fp-jobs-dlq-dev --query QueueUrl --output text)
aws sqs get-queue-attributes --queue-url "$Q" --attribute-names ApproximateNumberOfMessages
aws sqs receive-message --queue-url "$Q" --max-number-of-messages 10 --visibility-timeout 5 \
  --query 'Messages[].[MessageId,Body]' --output text
```
In the body, `"key":"incoming/<upload id>"` names the file. Then ask why it failed, by upload id and by message id:
```bash
aws dynamodb get-item --table-name fp-results-dev --key '{"upload_id":{"S":"<upload id>"}}'
aws logs tail /aws/lambda/fp-worker-dev --since 7d --filter-pattern '"<message id>"'
```

## 2. Decide
| What you see | Cause | Do |
|---|---|---|
| `FAILED` with a reason such as `not_a_png` | the file is bad | upload a correct file to the same key and go to step 3, or go to step 4 |
| no item, an error in the log | bug or missing permission | fix it, deploy, step 3 |
| no item, a timeout or throttling in the log | temporary | step 3 |
| no item, `NoSuchKey` in the log | the file is gone | step 4 |

## 3. Run the failed jobs again
This sends **every** message of the dead-letter queue back to the job queue.
```bash
D=$(aws sqs get-queue-attributes --queue-url "$Q" --attribute-names QueueArn --query Attributes.QueueArn --output text)
aws sqs start-message-move-task --source-arn "$D"
aws sqs list-message-move-tasks --source-arn "$D"
```
Check: the item says `DONE`, the dead-letter queue is empty, and the alarm goes back to `OK` after a few minutes.
A job that fails again comes back after 3 more tries.

## 4. Give up on a file
Bad files can stay: AWS deletes the message after 14 days. But the alarm stays on until then, so it cannot warn you
about the next failure. To empty the whole queue (**this cannot be undone**):
```bash
aws sqs purge-queue --queue-url "$Q"
```

## 5. Record
Add a line to `docs/incidents.md` (create it the first time): date, upload ids, cause, fix.

`scripts/check_pipeline.py` runs steps 1 to 3 for real with a test file (SPEC AC-7).
