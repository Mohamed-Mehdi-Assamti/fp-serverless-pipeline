# 0004 — API Gateway HTTP API as the front door

Date: 2026-12-23 · Status: **accepted**

## Context
A flood of requests must not burn the budget, and a presigned POST can be reused until it expires.
A Lambda Function URL is simpler and has no extra charge, but no built-in throttling.

## Decision
Use an API Gateway HTTP API with a stage throttle (1 request/s, burst 5) and IAM authorization: only requests signed
with AWS credentials of this account get a link (owner decision after review R2). About 1 USD per million requests, so close to 0 here.

## Consequences
The CI apply role gets API Gateway permissions. API ids are random, so the API itself is limited by name (`fp-*-<env>`),
but IAM has no name condition for routes, integrations, stages and tags: those are limited by path only.
Acceptable while this account holds nothing but this project.
