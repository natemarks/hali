# Plan: #78 a dry run with no changes prints unchanged

Contract: the issue body ("Contract wording").

## Approach
- `src/cli/mod.rs`: in the edit arm (~1036), the relate/unrelate arm (~1490) and the shared concept/type/relation summary helper (~2897), test `changes.is_empty()` before `dry_run`.
- Spec §9.5 text mode: "A command whose summary is `X|would X|unchanged` prints `unchanged` whenever `changes` is empty, dry run or not."
- `ROADMAP.md`: remove #78 (0.3 row and area row); "Last updated: 2027-01-02, against 135 open issues".

No CHANGELOG, no snapshot change. Security: not sensitive.

## Goal map
| # | Criterion | Checks |
|---|---|---|
| 1 | dry-run no-op prints unchanged: edit, relate, unrelate, concept edit, concept rename, and any other summary through the helper that can be a no-op | tests/cli_dry_run.rs |
| 2 | dry run with changes still prints would (guard) | tests/cli_dry_run.rs |
| 3 | --json unchanged for a no-op (guard) | tests/cli_dry_run.rs |
| 4 | spec states the rule | .goal/checks: "`unchanged` whenever `changes` is empty, dry run or not" |
| 5 | roadmap | .goal/checks: no #78; "against 135 open issues" |
