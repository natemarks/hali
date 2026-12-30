# Plan: #74 `concept add --alt`

Contract: the issue body (with "Contract wording") and its Agent Brief comment.

## Approach
- `core::concept::add` gains a positional `alt: &[String]` after `broader`; normalise label then aliases before resolving `--broader`; dedupe by folded key seeded with the prefLabel; `LABEL_TAKEN` per alias in order; `alt_labels` sorted as `concept show` sorts them.
- CLI: `--alt <LABEL>` repeatable on `concept add`, `value_parser = parse_label`, passthrough.
- Existing `concept::add` callers pass `&[]`. Add an `--alt` help example (review `cli_help_examples__help_examples.snap`). Add the spec §9.1 bullet.
- Security: not sensitive.

## Goal map
New files, each `#[cfg(feature = "goal")] mod goal`: `tests/core_concept_add_alt.rs`, `tests/cli_concept_add_alt.rs`; hand-written snapshots; all listed in `.goal/locked`.

| # | Criterion | Checks |
|---|---|---|
| 1 | Aliases written in the configured language, resolve in `show` and `find`; slug from prefLabel | core `add_writes_alt_labels` (also `de`), `slug_ignores_alts`; CLI `alt_labels_resolve_in_show_and_find`; golden `concept_add_alt_json` |
| 2 | Alias folding equal to prefLabel or earlier alias dropped, exit 0 | core `alt_equal_to_pref_or_earlier_alt_is_dropped`; CLI `duplicate_alt_is_silent` |
| 3 | Alias held by another Concept: `LABEL_TAKEN`, nothing written; other language not taken | core `alt_taken_by_pref_or_alt_is_label_taken`, `alt_taken_only_in_configured_language`; golden `alt_label_taken_json_envelope` |
| 4 | Invalid alias: usage error, nothing written | core and CLI `invalid_alt_is_usage_error` |
| 5 | Error order | core and CLI `error_order` |
| 6 | `--dry-run` lists altLabel triples, writes nothing | golden `concept_add_alt_dry_run_json`; CLI `concept_add_alt_dry_run_text` |
| 7 | Help shows `--alt`; spec describes it | CLI `help_lists_alt`; `.goal/checks/01-spec-concept-add.sh` |

Note: core goal tests use the 5-argument signature, so `make goal-tests` fails to compile until core lands.
