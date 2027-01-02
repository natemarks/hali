# Plan: #190 warn about unknown config keys

Contract: the issue body ("Contract wording").

## Approach
- `src/core/config.rs`: parse to `toml::Table` (syntax error stays CONFIG_INVALID, same message); walk it against known keys: top-level user, vocabulary, files, open, scan; user: name; vocabulary: language; files: dir; open: editor, system; scan: exclude, include_hidden, max_size. Descend only into known tables that are tables. Add `Config.unknown_keys: Vec<String>` (display names, unescaped, sorted). Deserialize `Raw` from the table.
- `src/cli/mod.rs`: in `execute`, print with `printable` in text mode; under `--json` hand them back so they print only on success.
- Spec §4.1, one sentence; docs/agent-usage.md §5, one line; ROADMAP.md: remove #190 (0.3 row, prose, area row), "Where things stand" says v0.2.1 is released with the four bugs, drop the 0.2.1 milestone row and prose item and renumber, count 137.

No new dependency, no snapshot, no CHANGELOG. Security: not sensitive.

## Goal map
| # | Criterion | Checks |
|---|---|---|
| 1 | `[open]` typo warned by name | tests/core_config.rs `open_unknown_key_is_reported`; tests/cli_config_warnings.rs `open_typo_warns_in_text_mode`, `every_config_reading_branch_warns` |
| 2 | every other table and top level, sorted, sub-table once | core `unknown_keys_in_every_table`; cli `one_sorted_line_per_key` |
| 3 | known keys only: silent (guard) | core `known_keys_report_nothing`; cli `known_keys_print_nothing` |
| 4 | exit code and stdout unchanged | cli `stdout_and_exit_unchanged` |
| 5 | --json failure: stderr one envelope (guard) | cli `json_error_stderr_stays_one_envelope` |
| 6 | escaping | cli `key_and_path_are_escaped` |
| 7 | invalid config: no warnings (guard) | cli `invalid_config_has_no_warnings` |
| 8 | non-config commands silent (guard) | cli `schema_and_help_do_not_warn` |
| 9 | spec says so | .goal/checks/01-docs.sh: `unknown key` in spec §4.1, `warning:` in agent-usage §5 |
| 10 | roadmap updated | .goal/checks/02-roadmap.sh: no `#190`, has "v0.2.1 is released", no `**0.2.1**` |
