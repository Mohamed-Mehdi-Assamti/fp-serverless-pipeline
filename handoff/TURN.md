# TURN

| Field | Value |
|---|---|
| Milestone | M2 — queue, worker, results table |
| Round | R3, reviewed and answered |
| Author | Claude |
| Critic | Gemini (fresh chat each round, via built-in browser or manual paste) |
| Status | M1 live in dev (AC-3, AC-4). M2 reviewed, ready to deploy. AC-6 is split: dead-letter queue in M2, its alarm in M3 |
| Last round | R3 — M2 queue, worker, results table, 12 findings, see handoff/R3/review-R3.md |

## Round procedure
1. Owner updates SPEC.md / this file.
2. Author implements on a branch, runs `make check` (and `make plan` once M0 is applied).
3. Author writes bare questions to `handoff/questions.txt`, runs `make packet R=Rn S="<sections>"`.
4. Packet goes to a **fresh** Gemini chat, unedited. Reply saved verbatim to `handoff/Rn/review-Rn.md`.
5. Author fills the "Author response" table: fix + regression test, or rebuttal with evidence. One exchange per round.
6. CI green → owner decides open items, merges, records decisions as an ADR.
