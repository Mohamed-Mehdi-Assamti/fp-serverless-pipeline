# TURN

| Field | Value |
|---|---|
| Milestone | M0 — bootstrap |
| Round | R1 done, decisions recorded |
| Author | Claude |
| Critic | Gemini (fresh chat each round, via built-in browser or manual paste) |
| Status | infra/bootstrap applied 2026-12-23 (16 resources). Next: AC-8, a PR that shows a plan through the OIDC role |
| Last round | R1 — infra/bootstrap, 14 findings, see handoff/R1/review-R1.md |

## Round procedure
1. Owner updates SPEC.md / this file.
2. Author implements on a branch, runs `make check` (and `make plan` once M0 is applied).
3. Author writes bare questions to `handoff/questions.txt`, runs `make packet R=Rn S="<sections>"`.
4. Packet goes to a **fresh** Gemini chat, unedited. Reply saved verbatim to `handoff/Rn/review-Rn.md`.
5. Author fills the "Author response" table: fix + regression test, or rebuttal with evidence. One exchange per round.
6. CI green → owner decides open items, merges, records decisions as an ADR.
