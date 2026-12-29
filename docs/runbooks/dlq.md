# Runbook: files that failed 3 times

Trigger: mail from the alarm `fp-jobs-dlq-not-empty-dev` (SPEC C-4). A file failed 3 times and its job now waits
in the dead-letter queue `fp-jobs-dlq-dev`. Nothing is urgent: other files keep being processed.

**Deadline: 7 days after the upload.** Then the file is deleted (SPEC C-7) and the job cannot run again.
You get one mail when the queue stops being empty. Later failures send no new mail until it was empty again.

Needs the owner's AWS login (`export AWS_PROFILE=fp`).

## 0. The other mail: `fp-jobs-stuck-dev`
A job has waited 15 minutes, so the worker is not taking jobs. Is the connection between queue and worker on?
```bash
aws lambda list-event-source-mappings --function-name fp-worker-dev \
  --query 'EventSourceMappings[].[State,StateTransitionReason]' --output text
```
It must say `Enabled`. If not, or if it is missing, run the last deploy again. If it is, read the newest log lines:
`aws logs tail /aws/lambda/fp-worker-dev --since 1h`. The jobs wait up to 7 days and run on their own after the fix.

## 1. Look
```bash
Q=$(aws sqs get-queue-url --queue-name fp-jobs-dlq-dev --query QueueUrl --output text)
aws sqs get-queue-attributes --queue-url "$Q" --attribute-names ApproximateNumberOfMessages
aws sqs receive-message --queue-url "$Q" --max-number-of-messages 10 --visibility-timeout 5 \
  --query 'Messages[].[MessageId,Body]' --output text
```
One call shows at most 10 messages, often fewer. Repeat it until you have seen them all.
In the body, `"key":"incoming/<upload id>"` names the file. Then ask why it failed, by upload id and by message id:
```bash
aws dynamodb get-item --table-name fp-results-dev --key '{"upload_id":{"S":"<upload id>"}}'
aws logs tail /aws/lambda/fp-worker-dev --since 14d --filter-pattern '"<message id>"'
```
Nothing there? A run that was cut off does not log the message id. Look for `'"Task timed out"'` or `'"Runtime exited"'`.

## 2. Decide
| What you see | Cause | Do |
|---|---|---|
| `FAILED` with a reason such as `not_a_png` | the file is bad | upload a correct file (below) or not, then step 4 |
| no item, an error in the log | bug or missing permission | fix it, deploy, step 3 |
| no item, a timeout or throttling in the log | temporary | step 3 |
| no item, `NoSuchKey` in the log | the file is gone | step 4 |

Replace a bad file like this. The content type must be right, and the new upload is processed on its own:
```bash
A=$(aws sts get-caller-identity --query Account --output text)
aws s3 cp <file> "s3://fp-uploads-$A-dev/incoming/<upload id>" --content-type image/png
```
Its old job is then no longer needed. Running it again (step 3) does no harm: the newer result stays.

## 3. Run the failed jobs again
This sends **every** message of the dead-letter queue back to the job queue, so do step 4 for bad files first.
```bash
D=$(aws sqs get-queue-attributes --queue-url "$Q" --attribute-names QueueArn --query Attributes.QueueArn --output text)
aws sqs start-message-move-task --source-arn "$D"
aws sqs list-message-move-tasks --source-arn "$D"
```
The move runs in the background: repeat the last command until it says `COMPLETED`.
Check: the item says `DONE`, the dead-letter queue is empty, and the alarm goes back to `OK` after a few minutes.
A job that fails again comes back after 3 more tries.

## 4. Drop a job that is not needed
A dropped job **cannot be brought back**. Bad files may also stay, AWS deletes the message after 14 days, but the
alarm stays on until then and cannot warn you about the next failure.

Take the messages for one minute, then delete the one you mean by its handle (the long text in the first column):
```bash
aws sqs receive-message --queue-url "$Q" --max-number-of-messages 10 --visibility-timeout 60 \
  --query 'Messages[].[ReceiptHandle,Body]' --output text
aws sqs delete-message --queue-url "$Q" --receipt-handle "<handle>"
```
Only if you have looked at **all** messages and need none of them, empty the whole queue:
```bash
aws sqs purge-queue --queue-url "$Q"
```

## 5. Record
Add a line to `docs/incidents.md` (create it the first time): date, upload ids, cause, fix.

`scripts/check_pipeline.py` runs the failure, the alarm and step 3 for real with a test file (SPEC AC-7).
