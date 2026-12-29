# TURN

| Field | Value |
|---|---|
| Milestone | M3 — read API, dead-letter alarm, runbook |
| Round | R4, reviewed and answered |
| Author | Claude |
| Critic | Gemini (fresh chat each round, via built-in browser or manual paste) |
| Status | M1 and M2 live in dev (AC-3, AC-4, AC-5, dead-letter part of AC-6 proven 2026-12-29). M3 reviewed, ready to deploy: it adds the alarm of AC-6, and AC-7 |
| Last round | R4 — M3 read API, alarm, runbook, 11 findings, see handoff/R4/review-R4.md |

## Round procedure
1. Owner updates SPEC.md / this file.
2. Author implements on a branch, runs `make check` (and `make plan` once M0 is applied).
3. Author writes bare questions to `handoff/questions.txt`, runs `make packet R=Rn S="<sections>"`.
4. Packet goes to a **fresh** Gemini chat, unedited. Reply saved verbatim to `handoff/Rn/review-Rn.md`.
5. Author fills the "Author response" table: fix + regression test, or rebuttal with evidence. One exchange per round.
6. CI green → owner decides open items, merges, records decisions as an ADR.
