# 0005 — X-Ray tracing without a tracing library

Date: 2026-12-29 · Status: **accepted** (owner chose tracing for M4)

## Context
Lambda's own X-Ray support shows how long a run took, but not which file it was or which step was slow.
The X-Ray SDK for that has been in maintenance mode since 2026-02-25. AWS recommends OpenTelemetry, which adds a large
layer and slower cold starts. Our zip has no dependencies today, and boto3 comes with Lambda.

## Decision
Turn on Lambda active tracing. `fp.tracing.step` sends each step as an X-Ray subsegment to the X-Ray daemon that Lambda
runs next to the code, in the documented UDP format. Every step carries the upload id as an annotation.

## Consequences
About 40 lines to maintain, no dependency. The upload link and the processing are two separate traces, because the
browser or curl upload in between is not traced: the filter `annotation.upload_id = "<upload id>"` shows both.
If AWS ever removes the daemon from Lambda, steps silently disappear and nothing else breaks. Then move to OpenTelemetry.
