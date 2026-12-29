# 0003 — Checkov suppressions for a dev-tier project

Date: 2026-12-19 · Status: **proposed** (from Critic round R0; owner to accept or edit)

## Context
Checkov's AWS defaults target production. Some checks conflict with SPEC or add cost with no benefit here.

## Decision (proposed)
Skip in `.checkov.yaml`: CKV_AWS_338 (conflicts with SPEC C-2), CKV_AWS_144, CKV_AWS_18, CKV_AWS_158,
CKV_AWS_145 (SSE-S3 satisfies AC-3).
Never skip IAM wildcard checks (CKV_AWS_289/290/355), log retention (CKV_AWS_66) or public access block (CKV2_AWS_6).

Added in M1 (2026-12-29, proposed): CKV_AWS_117 (SPEC C-1), CKV_AWS_272. CKV_AWS_50 was skipped until M4 added X-Ray.
Single-resource skips sit next to the code they cover, so later resources are still checked: CKV_AWS_21, CKV_AWS_76,
CKV_AWS_115, CKV_AWS_116, CKV_AWS_173, and CKV2_AWS_62 on both buckets (moved out of the global list after review R2).
M2 adds CKV_AWS_28 and CKV_AWS_119 on the results table. M3 adds CKV_AWS_26 on the alert topic.

## Consequences
Every new skip needs a reason, either in `.checkov.yaml` (whole project) or in a `#checkov:skip` comment next to the
resource (preferred), and an update to this ADR.
