# Plan: #77 add resolves Types and tags before reading any file

Contract: the issue body ("Contract wording").

## Approach
1. `src/core/resource.rs`: `pub fn check_add_refs(ctx, store, types, tags) -> Result<(), Error>` calling `resolve_types` then `resolve_tags`. `add_all` unchanged.
2. `src/cli/mod.rs` Add arm: call it after `load_store`, before `inspect_all`; call `resource::normalise_title` in the pre-store block next to the `--title`-with-two-paths check.
3. Spec §9.1: the "`add` error order" paragraph from the contract, containing "`add` error order" and "No file is opened or hashed".
4. `ROADMAP.md`: remove #77 (0.3 row and area row); "Last updated" 2027-01-02, against 136 open issues.

No CHANGELOG, no snapshot change. Security: not sensitive.

## Goal map
CLI tests: tests/cli_add_order.rs. Core: tests/core_resource.rs.

| # | Criterion | Checks |
|---|---|---|
| 1 | unknown tag beats missing file | `unknown_tag_beats_missing_file` |
| 2 | unknown Type beats missing file and unknown tag | `unknown_type_beats_missing_file`, `unknown_type_beats_unknown_tag_and_missing_file`; core `check_add_refs_type_before_tag` |
| 3 | no file read while a ref is unknown | `unknown_tag_beats_unreadable_file` (skip as root), `unknown_tag_beats_directory`, `unknown_tag_beats_possible_move`; store unchanged |
| 4 | usage errors still win (guard) | `usage_errors_beat_unknown_tag` |
| 5 | invalid --title beats unknown tag (guard: clap's `parse_title` already does this, so approach step 2's `normalise_title` call is not needed) | `invalid_title_beats_unknown_tag` |
| 6 | spec states order | .goal/checks |
| 7 | roadmap | .goal/checks: no `#77` in ROADMAP.md; count 136 |
