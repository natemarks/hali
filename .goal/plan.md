# Plan: #98 let unrelate and forget proceed when they add no new SHACL violation

Contract: the issue body ("Contract wording").

## Approach
1. `src/core/validate.rs`: `pub(crate) fn guard_repair(store, extra, removed)`: `after = check(store, extra, removed)`; if empty, Ok. Else `before = check(store, &[], &[])`; new = after minus before; Ok if empty, else SHACL_VIOLATION listing only the new ones. `guard` unchanged.
2. `src/core/mod.rs`: the "the change would add <n> SHACL violation(s) to the store; nothing was written" constructor.
3. Use `guard_repair` in `relation::unrelate` and `resource::forget` only. `scan --prune` stays on `guard`.
4. Spec: §2.7 "every later mutation except `unrelate` and `forget`, which proceed when they add no violation that was not there before"; the `unrelate` and `forget` bullets in §9 (forget step becomes "SHACL (no new violation)").
5. Update comments made inaccurate in tests.

No CHANGELOG, no glossary term, no schema change. Security: not sensitive.

## Goal map
Tests: tests/core_repair.rs, tests/cli_repair.rs (goal-tagged), snapshots listed in .goal/locked.

| # | Criterion | Checks |
|---|---|---|
| 1 | Two dangling relations unrelated in turn, then validate passes | core `unrelate_clears_two_dangling_in_turn`, core_relation `unrelate_proceeds_past_a_dangling_relation`; cli `unrelate_two_dangling_then_validate_conforms`, `unrelate_dangling_json` + golden |
| 2 | forget proceeds past an existing violation | core `forget_proceeds_past_existing_violation`; cli `forget_yes_proceeds_past_existing_violation` |
| 3 | --dry-run of both reports success, writes nothing | cli `dry_run_repairs_report_and_write_nothing` |
| 4 | forget still asks for confirmation | cli `forget_asks_in_nonconforming_store` |
| 5 | Adding a violation is refused, listing only new ones | core `forget_adding_violation_refused_lists_only_new`, `unrelate_adding_violation_refused_lists_only_new`, `unrelate_adding_a_repeat_of_an_existing_result_is_refused` (results are counted); cli `repair_refused_json_envelope` + golden |
| 6 | relate and scan --prune still refuse (guard) | core `relate_still_requires_conformance`, `scan_prune_still_requires_conformance` |
| 7 | Spec says so | .goal/checks/01-spec-repair-mutations.sh: the new wording present, "every later mutation until it is removed" gone |
| 8 | A violation already there is not counted as new because its report differs between runs (a shape with two `sh:message`s in one language) | core `unrelate_beside_a_shape_with_two_messages_always_succeeds` |

Two existing tests in tests/core_relation.rs contradict the contract and were rewritten in the goal commit: the `unrelate` half of `dangling_relation_makes_every_mutation_fail_shacl` (now `dangling_relation_makes_relate_fail_shacl`, plus the goal test `unrelate_proceeds_past_a_dangling_relation`, row 1), and `forget_blocked_before_shacl`, whose `forget --force` of r1 adds no violation (it now uses r3, which adds one; passes before and after).
