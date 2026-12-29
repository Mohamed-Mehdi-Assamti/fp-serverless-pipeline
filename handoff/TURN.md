# TURN

| Field | Value |
|---|---|
| Milestone | M5 — README, diagram, demo, delete-and-rebuild proof |
| Round | R5, reviewed and answered |
| Author | Claude |
| Critic | Gemini (fresh chat each round, via built-in browser or manual paste) |
| Status | M1 to M3 live in dev (AC-3 to AC-7 proven 2026-12-29, alarm mail received). M4 live (alarms, traces and policies checked 2026-12-29). M5 written, AC-9 proven 2026-12-29 (deleted from the laptop, rebuilt by CI, all live checks passed). Demo video open. No review round: docs, one demo script and one permission less |
| Last round | R5 — M4 dashboard, tracing, checks, 12 findings, see handoff/R5/review-R5.md |

## Round procedure
1. Owner updates SPEC.md / this file.
2. Author implements on a branch, runs `make check` (and `make plan` once M0 is applied).
3. Author writes bare questions to `handoff/questions.txt`, runs `make packet R=Rn S="<sections>"`.
4. Packet goes to a **fresh** Gemini chat, unedited. Reply saved verbatim to `handoff/Rn/review-Rn.md`.
5. Author fills the "Author response" table: fix + regression test, or rebuttal with evidence. One exchange per round.
6. CI green → owner decides open items, merges, records decisions as an ADR.
