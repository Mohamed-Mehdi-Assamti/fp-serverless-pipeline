# 0002 — Serverless, Lambda outside a VPC, no NAT Gateway

Date: 2026-12-19 · Status: accepted

## Context
Budget cap of 1500 MAD total. A NAT Gateway bills hourly plus per GB and would dominate cost.
No component needs private networking: S3, SQS, DynamoDB and SNS are reached over AWS public endpoints with IAM.

## Decision
Lambda functions run outside any VPC. No NAT Gateway, no always-on compute (SPEC C-1).

## Consequences
Near-zero idle cost. If a later milestone needs a private resource (e.g. RDS), a new ADR must
compare VPC endpoints against NAT cost before anything is created.
