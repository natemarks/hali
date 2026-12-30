# Plan: #163 bare scan treats an empty root with cataloged Resources as unavailable

Contract: the issue body ("Contract wording") and its Agent Brief comment.

## Approach
- `core::scan::empty_roots(&Store, &[RootScan])`: roots whose entries hold no `Walked::File` and that have a cataloged Resource under them.
- `cli` `scan_remembered`: move those from `roots` to `unavailable` (remembered root, fixed reason), sort by root, before `scanned_roots`/`unavailable_roots` are computed.
- Spec §7 and §9.1 **Bare scan:**. No CHANGELOG (the project has none). No new snapshot.
- Security: not sensitive.

## Goal map
| # | Criterion | Checks |
|---|---|---|
| 1 | Emptied root keeps its Resources, listed in `unavailable` (JSON and text), `roots.json` unchanged | CLI `emptied_root_is_unavailable`, `emptied_nested_root_is_not_pruned_by_outer_root` (green guard); core `empty_root_with_resources_is_unavailable` |
| 2 | Only hidden, excluded or skipped entries counts as empty; its skips are still reported (spec §7) | CLI hidden-only variant, `unavailable_empty_root_keeps_its_skips`; core `only_skipped_or_unwalked_entries_is_empty` |
| 3 | Empty root with nothing cataloged is scanned | CLI and core `empty_root_without_resources_*` (CLI is a green guard) |
| 4 | `scan <root> --prune` still forgets | CLI `explicit_scan_prunes_emptied_root` (green guard) |
| 5 | Spec says so | `.goal/checks/01-spec-empty-root.sh` |

Goal tests go in new goal-tagged test files or modules; guards that pass today are expected.
