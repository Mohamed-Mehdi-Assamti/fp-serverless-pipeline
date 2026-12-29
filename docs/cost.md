# Monthly cost estimate (SPEC section 4)

List prices for `eu-west-3` from AWS's public price list, read 2026-12-29. Free amounts are not subtracted, so the
real bill should be lower. Infracost is not used: it needs an account and an API key.

## M2: queues, worker, results table

| Part | Price | Quiet month (1,000 files, 1 s each) |
|---|---|---|
| SQS requests | 0.40 USD per million, first million free | 0.26 USD, or 0 with the free million |
| Lambda worker, 1 GB arm64 | 0.0000133334 USD per second + 0.20 USD per million runs | 0.01 USD |
| DynamoDB writes and storage | 0.7423 USD per million writes, first 25 GB free | under 0.01 USD |
| CloudWatch Logs | 0.5985 USD per GB, first 5 GB free | under 0.01 USD |
| **Total** | | **about 0.30 USD, close to 0 with the free amounts** |

The SQS line is there even with no uploads: Lambda keeps asking the queue for work. The figure assumes 5 pollers
that each wait 20 seconds, about 650,000 requests a month. Check it against the real bill after one month.

## M3: read API, alarm, email

| Part | Price | Quiet month |
|---|---|---|
| CloudWatch alarm | 0.10 USD per alarm, first 10 free | 0.10 USD, or 0 with the free alarms |
| Alarm mails | first 1,000 a month free, then 2 USD per 100,000 | 0 |
| Reading results | 0.1487 USD per million table reads, plus the API of M1 | under 0.01 USD |

## M4: dashboard and tracing

| Part | Price | Quiet month |
|---|---|---|
| Dashboard | first 3 free (up to 50 metrics each) | 0 |
| Second alarm (stuck jobs) | 0.10 USD, first 10 alarms free | 0.10 USD, or 0 with the free alarms |
| X-Ray traces | first 100,000 a month free, then 5 USD per million | 0 |

## Real bill

Read with `scripts/cost_report.py` on 2026-12-29, the day M1 to M4 went live: **0.00 USD** of the 5 USD budget, before
credits. One day says little about a month, so read it again after four weeks.

## Worst case

`maximum_concurrency = 2` caps the worker. Two workers busy for a whole month are 5.2 million seconds, about
**69 USD**. That is above the 5 USD target, but it needs millions of uploads from someone who holds AWS credentials
of this account. The budget emails warn at 50 % and 100 %, they do not stop anything.
Tracing adds up to about 13 USD per function: Lambda traces one request per second plus 5 % of the rest, which is
at most about 2.8 million traces a month. A lower X-Ray sampling rate would cut that if traffic ever grows.
A bad file runs 3 times before it reaches the dead-letter queue, so it costs 3 times as much as a good one.
