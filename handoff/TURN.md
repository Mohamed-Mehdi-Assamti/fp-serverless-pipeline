# TURN

| Field | Value |
|---|---|
| Milestone | M1 — upload bucket + presign API |
| Round | R2 done, fixes in |
| Author | Claude |
| Critic | Gemini (fresh chat each round, via built-in browser or manual paste) |
| Status | M1 ready to deploy. Order: apply infra/bootstrap from the laptop first, then merge, then approve the `dev` deploy |
| Last round | R2 — M1 upload API, 10 findings, see handoff/R2/review-R2.md |

## Round procedure
1. Owner updates SPEC.md / this file.
2. Author implements on a branch, runs `make check` (and `make plan` once M0 is applied).
3. Author writes bare questions to `handoff/questions.txt`, runs `make packet R=Rn S="<sections>"`.
4. Packet goes to a **fresh** Gemini chat, unedited. Reply saved verbatim to `handoff/Rn/review-Rn.md`.
5. Author fills the "Author response" table: fix + regression test, or rebuttal with evidence. One exchange per round.
6. CI green → owner decides open items, merges, records decisions as an ADR.
