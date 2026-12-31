# Plan: #164 a bare scan never relinks Resources of an unavailable root

Contract: the issue body ("Contract wording") and its Agent Brief comment.

## Approach
- `core::scan::scan_roots`, match_moves loop: when the recorded path is under any unavailable root, treat `Relinked(j)` as `Ambiguous(vec![j])`. Update the doc comment.
- Spec §7 and §9.1 **Bare scan:**. No CHANGELOG, no snapshot change.
- Security: not sensitive.

## Goal map
| # | Criterion | Checks |
|---|---|---|
| 1 | Keeps its path, `ambiguous` with the copy | core `unavailable_resource_is_ambiguous_not_relinked`; CLI `emptied_roots_resource_is_ambiguous_with_its_copy` |
| 2 | Copy not registered | same two tests |
| 3 | Moves between available roots relink (guard) | core `cross_root_move_relinks_beside_an_unavailable_root` |
| 4 | Spec says so | `.goal/checks/01-spec-unavailable-not-relinked.sh` |
| 5 | Unavailable root inside a scanned root | core `nested_unavailable_resource_is_ambiguous` |
| 6 | Shared content leaves both `ambiguous` (guard) | core `unavailable_resource_still_claims_its_content` |
