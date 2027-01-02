# Plan: #152 refuse add and explicit relink for files inside the data or state dir

Contract: the issue body ("Contract wording").

## Approach
- `src/cli/mod.rs`: `refuse_own_files(cmd, args)`: data = real data dir, state = real state dir (if resolvable). For each arg in order, if `paths::real_path` resolves and is in either (`own_dir`), return a USAGE error with the file-oriented message; if it does not resolve, skip it.
- Call it for `add` before the store is opened or locked, and for explicit relink after the existing usage checks and before `<ref>` is resolved.
- Spec §6 (**What can be a Resource**) and §9.1 (**Relink:** usage errors, and wherever `add`'s errors live): "A file inside hali's data dir or state dir (compared on real paths, so symlinks are resolved) is never a Resource. `add` and `relink <ref> <path>` refuse it with a usage error, exit 2, nothing written."

No CHANGELOG, no snapshot change. Security: SENSITIVE (security-reviewer too).

## Goal map
| # | Criterion | Checks |
|---|---|---|
| 1 | add of a store file refused, also --dry-run | tests/cli_resource.rs `add_refuses_file_in_data_dir` |
| 2 | via symlink, symlinked data dir, `..` | `add_refuses_data_dir_file_via_symlink` |
| 3 | multi-path add adds nothing | `add_multi_path_with_data_dir_file_adds_nothing` |
| 4 | before the store is read (corrupt store), no .lock | `add_data_dir_refusal_before_store_read` |
| 5 | state dir file refused | `add_refuses_file_in_state_dir` |
| 6 | explicit relink refused, with/without --force | tests/cli_relink.rs `explicit_relink_refuses_data_dir_file` |
| 7 | relink via symlink and state dir | `explicit_relink_refuses_own_dir_via_symlink_and_state_dir` |
| 8 | before <ref> is resolved | `explicit_relink_own_dir_before_ref` |
| 9 | spec says so | .goal/checks: greps §6 and §9.1 |
