# Plan: #159 keep a Resource whose renamed file a scan filter hides

Contract: the issue body ("Contract wording").

## Approach
1. `core::scan::scan_roots` walk loop: keep `withheld: BTreeMap<String, Withheld>` for new paths the filters rule out (not known or registered paths). `too_large` and name-ruled-out files store the byte size and are not opened; content-ruled-out files store the facts already hashed. Remove the entry when another root registers the path. `skips` for `too_large` is unchanged.
2. After the `match_moves` loop: Missing Resources under a scanned root, not relinked, not ambiguous, not under an unavailable root, recorded with size > 0 and a checksum.
3. In byte order, for each non-empty withheld path whose size matches one: use its facts or `inspect` once; on equal size and SHA-256 attach it to every such Resource; ignore errors. Push those into `ambiguous` (candidates capped at MAX_CANDIDATES) so they are not pruned.
4. Spec §7 and §9.1 Scan; one sentence in docs/agent-usage.md §10.
5. Update the doc comment of `scan_roots` and the module comment in tests/core_scan.rs if it is made inaccurate (not goal-owned).

No CHANGELOG, no snapshot change. Security: not sensitive.

## Spec wording
- §9.1 **New files**: a file over `max_size` "is skipped `too_large` and not opened unless a Missing Resource has its byte size (**Moves**)"; likewise for the name-ruled-out case.
- §9.1 **Moves**, append: "A new file that the filters keep from being registered (over `max_size`, or ruled out by `--media-type` by its name or its content) is never a move candidate, but it still protects. When a Missing Resource under a scanned root, not under an unavailable root and left unmatched by the moves, has the byte size and SHA-256 of such files, that Resource is `ambiguous` with those files as its candidates: nothing about it changes and it is never pruned. The files are still not registered, and a `too_large` one stays in `skipped`. Such a file is opened at most once, and only when such a Resource has its byte size. One that cannot be read is no match and is not reported."
- §7, the "Filters gate only new registrations" sentence, append: "but a file they hide still keeps a Missing Resource with its content from being pruned (§9.1 **Moves**)."

## Goal map
Core tests: tests/core_scan_filtered.rs. CLI tests: tests/cli_scan_filtered.rs. Goal-tagged `mod goal`, like #164.

| # | Criterion | Checks |
|---|---|---|
| 1 | --media-type hidden rename (by name or content): ambiguous, not pruned | cli `media_type_filter_keeps_renamed`; core `name_ruled_out_file_protects`, `content_ruled_out_file_protects` |
| 2 | --max-size the same, still `too_large` in skipped | cli `max_size_filter_keeps_renamed`; core `too_large_file_protects` |
| 3 | No matching content: still pruned (guard) | cli `unmatched_is_still_pruned`; core `same_size_other_content_is_pruned` |
| 4 | Filtered file never registered or relinked | core `filtered_match_is_never_registered` |
| 5 | Opened only on size match, at most once | core `filtered_opened_only_on_size_match` |
| 6 | An unfiltered match still relinks (guard) | core `real_candidate_wins` |
| 7 | Same without --prune and under --dry-run | cli `no_prune_and_dry_run_report_ambiguous` |
| 8 | Bare scan applies each root's filters | core `bare_scan_uses_each_roots_filters` |
| 9 | Unavailable or unscanned roots not checked (guard) | core `outside_roots_untouched` |
| 10 | Spec says so | .goal/checks: distinctive phrases of the spec wording |
| 11 | Agent doc says so | .goal/checks: a §10-scoped phrase in docs/agent-usage.md |
