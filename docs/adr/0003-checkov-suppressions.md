# 0003 — Checkov suppressions for a dev-tier project

Date: 2026-12-19 · Status: **proposed** (from Critic round R0; owner to accept or edit)

## Context
Checkov's AWS defaults target production. Some checks conflict with SPEC or add cost with no benefit here.

## Decision (proposed)
Skip in `.checkov.yaml`: CKV_AWS_338 (conflicts with SPEC C-2), CKV_AWS_144, CKV_AWS_18, CKV_AWS_158,
CKV_AWS_145 (SSE-S3 satisfies AC-3), CKV2_AWS_62 (state bucket only; upload bucket configures notifications in M1).
Never skip IAM wildcard checks (CKV_AWS_289/290/355), log retention (CKV_AWS_66) or public access block (CKV2_AWS_6).

Added in M1 (2026-12-29, proposed): CKV_AWS_117 (SPEC C-1), CKV_AWS_115 (new accounts cannot reserve concurrency),
CKV_AWS_272, CKV_AWS_173 (no secrets in variables), CKV_AWS_50 (X-Ray is M4). Four single-resource skips sit next to the code
they cover: CKV_AWS_21, CKV_AWS_116, CKV_AWS_309, CKV_AWS_76.

## Consequences
Every new skip needs a line in `.checkov.yaml` with its reason and an update to this ADR.
