# Plan for #29: Neovim plugin, find picker and opening Resources

Approved by standing instruction on 2026-11-29 (unattended run for #27-#32), with all planner defaults. The contract (decisions 1-16, acceptance criteria, out of scope, security) is the "Groomed contract" section of issue #29. Three decisions are flagged for the maintainer in the PR: 1 (`lua-test` stays out of `static`; spec §13.2 changes), 2 (#185 folded in; the PR closes it) and 15 (a Neovim setup action in CI, pinned by SHA). This branch carries one cherry-picked, unrelated commit: the `url` lockfile bump from PR #222.

## Facts (verified by the planner with headless probes)

Neovim 0.12.3 (`nvim` on PATH); plenary.nvim 74b06c6c75e4eeb3108ec01852001636d85a932b and telescope.nvim 7d324792b7943e4aa16ad007212e6acc6f9fe335 work headless (a `pickers.new` picker over `finders.new_table` opens, `picker.manager:num_results()` is awaitable with `vim.wait`, `nvim_feedkeys("<CR>", "x")` fires a replaced `select_default`); `vim.system` THROWS on a missing binary (wrap in `pcall`); a timeout gives `code=124, signal=15`; `fnamemodify(p, ":~")` is safe for home-relative paths; `vim.cmd.edit(path)` expands `%` and `#` (E499), so use `vim.cmd({cmd="edit", args={path}, magic={file=false, bar=false}})`. stylua 2.6.0 is installed at ~/bin/stylua. There is no Lua code in the repo yet and no `make lua-test`.

## Module layout (the skeleton #30-#32 extend)

- `plugin/hali.lua`: the `:Hali` command (`nargs="?"`, completion from `require("hali").subcommands`), guarded by `vim.g.loaded_hali`; nothing required eagerly; no keymaps.
- `lua/hali/init.lua`: `setup`, `find`, `command(fargs)`, `M.subcommands = { find = M.find }`.
- `lua/hali/config.lua`: defaults `{cmd="hali", max_results=5000}`, `vim.validate`, `get()`; each `setup` merges onto the defaults; unknown keys WARN and are ignored.
- `lua/hali/cli.lua`: the ONLY file that starts a process. `READ_ONLY = { find = true }`; `run(args, on_done)` refuses any other subcommand without spawning; argv = `cmd` list (or `{cmd}`) + `find --json --limit <max_results>`, never a shell, a string `cmd` is never split; `pcall(vim.system, argv, {text=true, timeout=cli.timeout_ms})` with `timeout_ms = 15000` (overridable in tests only); result handled in `vim.schedule`; `vim.json.decode`; the error envelope becomes an ERROR notification (message, `suggested_fix`, `Suggested command: <suggested_command>` when not null; never run); non-JSON stderr (first 500 chars with the exit code), invalid stdout, missing binary and timeout each give an ERROR with no Lua error and no picker; `truncated` gives WARN `hali: showing <n> of <total> Resources; raise max_results in setup()` and still opens the picker; zero results give INFO and no picker.
- `lua/hali/entry.lua`: `parts(record)` -> `(text, highlights)`, `make(record)` (value = the unchanged record, ordinal = title + every tag's id and label + home-relative path, display), `home_relative(path)`; line order: devicon (lazy `pcall(require, "nvim-web-devicons")`, nothing when absent), title, Types joined with `, ` or `—`, tags as `#<concept id>`, home-relative path, then `[missing]` (Missing), `↗` (not editable and not Missing) or nothing; a Missing line uses `HaliMissing` (`default=true`, links to `Comment`).
- `lua/hali/open.lua`: `LAUNCHABLE` exact case-insensitive set (decision 2), `run(record, how)` with `how` in `edit|split|vsplit|tab|system|yank`; Missing never opens a buffer and never reaches `vim.ui.open` (WARN suggesting `hali relink`); launchable types never reach `vim.ui.open` (WARN refusal; `<CR>` on an editable launchable Resource still edits); the only file that calls `vim.ui.open`; structured non-magic Ex commands; paths only as argv or structured Ex args.
- `lua/hali/pickers.lua`: `resources(results, {prompt_title})`, a generic Telescope picker (`finders.new_table` + `entry.make`, `conf.generic_sorter`, `previewer=false`); `attach_mappings` replaces `select_default`, `select_vertical`, `select_horizontal`, `select_tab` and maps `<C-o>` and `<C-y>` in i and n modes; each action acts on the entry under the cursor and closes the picker. Without Telescope: ERROR "hali: find needs telescope.nvim".
- `lua/telescope/_extensions/hali.lua`: `register_extension{ exports = { find = ..., hali = ... } }`.

## Test harness (goal-owned; every file in `.goal/locked`)

- `spec/minimal_init.lua`: puts the repo root, `$HALI_PLENARY_DIR` and `$HALI_TELESCOPE_DIR` (defaults `.deps/plenary.nvim`, `.deps/telescope.nvim`) on the runtimepath, sources their plugin files and `plugin/hali.lua`, sets `noswapfile`, and replaces `vim.ui.open` with a recording stub that never launches anything.
- `spec/helpers.lua`: fake setup/reset, argv-log reading, notify capture, `wait_for_picker()` (`vim.wait` on `TelescopePrompt` and `manager:num_results()`; no fixed sleeps).
- `spec/fixtures/hali`: POSIX sh fake (mode 0755, added to the `shellcheck` target); prints the golden file named by `HALI_FAKE_STDOUT` or `HALI_FAKE_STDERR` (an insta `.snap` path, front matter removed), exits with `HALI_FAKE_EXIT` (default 0), sleeps `HALI_FAKE_SLEEP`, appends its argv to `HALI_FAKE_LOG` (one call per line, tab separated).
- `.stylua.toml`: `column_width=100`, `indent_type="Spaces"`, `indent_width=2`, `quote_style="AutoPreferDouble"`, `call_parentheses="Always"`, `syntax="LuaJIT"`; the test-author formats every locked Lua file with stylua 2.6.0 so `make static` never rewrites them.
- Goal specs live in `spec-goal/*_spec.lua` (paths inside are repo-root-relative so they work after settle moves them to `spec/`). The cargo goal tag cannot apply to Lua, so use the path-based mechanism: `GOAL_TAG_PATHS := spec-goal` and `GOAL_SETTLE_MV := s#^spec-goal/#spec/#` in the Makefile (in a `goal:` commit; read scripts/goal-settle.sh and scripts/goal-lib.sh first). `make lua-test` defaults to `spec/`, which has no `*_spec.lua` during the PR, so the red specs never reach the pre-commit hook or CI; the red lives in `.goal/checks/{lua-goal,lua-test-target,static-wiring,ci-wiring,docs}.sh` (executable, shellcheck-clean, deleted at settle).
- `tests/snapshots/cli_find__find_json_truncated.snap` from the real CLI via one added `snapshot_stdout("cli_find__find_json_truncated", &out)` for `--json find --limit 1` in `tests/cli_find.rs::find_paged_json` (a fixture; lock the `.snap`).

## Goal map

| # | Criterion | Check | Expected failure today |
|---|---|---|---|
| 1a | `:Hali find` opens the find picker; `:Hali` alone or an unknown subcommand gives a usage ERROR | `spec-goal/command_spec.lua` | `E492: Not an editor command: Hali find` |
| 1b | `:Telescope hali find` and `:Telescope hali` open the same picker | `command_spec.lua` | extension doesn't exist |
| 1c | `setup` merges onto the defaults, calls do not accumulate, invalid values raise, unknown keys warn | `spec-goal/setup_spec.lua` | `module 'hali' not found` |
| 1d | Without `setup`, the default `hali` is found on PATH (fake dir prepended) and `--limit 5000` is passed | `setup_spec.lua` | module not found |
| 1e | No keymaps in any mode (n,i,v,x,s,o,c,t) after loading the plugin and `setup` | `command_spec.lua` | `plugin/hali.lua` missing |
| 2a | argv is exactly `<cmd...> find --json --limit <max_results>` for string and list `cmd`; a string `cmd` with a space is not split | `spec-goal/cli_spec.lua` | `module 'hali.cli' not found` |
| 2b | Asynchronous: with `HALI_FAKE_SLEEP=0.3` `:Hali find` returns before the picker opens | `command_spec.lua` | E492 |
| 2c | `truncated` WARNs with shown/total and `max_results`, picker still opens (serves `cli_find__find_json_truncated.snap`) | `cli_spec.lua` | module not found |
| 2d | Error envelope: ERROR with message and `suggested_command` (null gives no "Suggested command" line), no picker, nothing but `find` spawned (`cli_tag__unknown_concept_json_envelope.snap` exit 1; `cli_lock__store_locked_json_envelope.snap` exit 3) | `cli_spec.lua` | module not found |
| 2e | Non-JSON stderr, invalid stdout, missing binary, timeout (`cli.timeout_ms=200`, `HALI_FAKE_SLEEP=2`): each an ERROR, no Lua error, no picker | `cli_spec.lua` | module not found |
| 2f | Empty results: INFO, no picker (`cli_find__find_json_empty.snap`) | `cli_spec.lua` | module not found |
| 3a | Devicon with its highlight when installed; none and no error when absent | `spec-goal/entry_spec.lua` | `module 'hali.entry' not found` |
| 3b | `↗` on non-editable non-Missing Resources (README.md, data.csv, app.desktop in `cli_open__find_open_config_json.snap`); none on editable | `entry_spec.lua` | module not found |
| 3c | Missing: `[missing]`, no `↗`, whole line `HaliMissing` linking to `Comment` (`cli_find__find_tag_json.snap`) | `entry_spec.lua` | module not found |
| 3d | Home-relative: HOME=/TMP turns `/TMP/files/notes.txt` into `~/files/notes.txt`; `/fixtures/...` stays absolute; `/TMPX/...` unchanged | `entry_spec.lua` | module not found |
| 3e | Types joined or `—`, tags `#id`; the ordinal has title, tags and path; typing `plant` narrows to "dog plant doc" | `entry_spec.lua`, `command_spec.lua` | module not found / E492 |
| 4a | `<CR>` on an editable Resource edits a buffer named exactly its path; a path containing ` %#\|` and a backtick is kept literally | `spec-goal/open_spec.lua` | module not found |
| 4b | `<C-v>`, `<C-x>`, `<C-t>` on an editable Resource: vsplit, split, new tab | `open_spec.lua` | E492 |
| 4c | `<CR>` and the split keys on a non-editable Resource call `vim.ui.open(path)` once and create no buffer | `open_spec.lua` | module not found |
| 4d | `<C-o>` on an editable non-launchable Resource calls `vim.ui.open` | `open_spec.lua` | module not found |
| 4e | `<C-y>` puts the absolute path in `v:register`, also for Missing | `open_spec.lua` | module not found |
| 4f | Missing with `<CR>`, `<C-v>`, `<C-x>`, `<C-t>`, `<C-o>`: no buffer at its path, no `vim.ui.open`, a WARN containing `hali relink`, no `relink` in the argv log | `open_spec.lua` | E492 |
| 4g | #185: `app.desktop` (`application/x-desktop`) via `<CR>` or `<C-o>`, and `run.sh` (`application/x-shellscript`, editable) via `<C-o>`, never reach `vim.ui.open` and WARN; `<CR>` on `run.sh` still edits | `open_spec.lua` | module not found |
| 4h | §5.3 states the launchable refusal | `.goal/checks/docs.sh` (grep `x-desktop` inside the §5.3 section) | grep exit 1 |
| 5a | The goal specs pass through `make lua-test LUA_SPECS=spec-goal`, each file reporting `Failed : 0` and `Errors : 0` | `.goal/checks/lua-goal.sh` | `No rule to make target 'lua-test'` |
| 5b | `make lua-test` passes on `spec/` and fails on a failing spec (nothing in it cannot pass); temporary XDG dirs; pinned 40-hex plenary and telescope revisions verified; `.deps/` in `.gitignore` | `.goal/checks/lua-test-target.sh` | no rule |
| 5c | stylua 2.6.0: `stylua-check` in `static-check`, formatting in `static`, a version guard (`STYLUA_VERSION := 2.6.0`); `make stylua-check` passes; `.stylua.toml` present | `.goal/checks/static-wiring.sh` | `No rule to make target 'stylua-check'` |
| 5d | `unit`, `static` and `static-check` never need nvim or run `lua-test` | `static-wiring.sh` | passes today (guards the default) |
| 5e | CI: a `lua-test` job runs `make lua-test` on Neovim 0.12.3 via a setup action pinned by 40-hex SHA; the static-check job installs stylua 2.6.0; every `uses:` is pinned to 40 hex; workflow `permissions: contents: read` | `.goal/checks/ci-wiring.sh` | grep exit 1 |
| 5f | A truncated golden exists from the real CLI | `tests/cli_find.rs::find_paged_json` + locked `.snap` | fixture |
| 5g | AGENTS.md and spec §13.2 match the wiring (`arrives with its ticket` gone; the §13.2 `static` row has no `lua-test`) | `.goal/checks/docs.sh` | grep finds the old text |
| 6a | `cli.run` refuses every subcommand outside `{find}` (add, new, scan, edit, relate, unrelate, forget, refresh, relink, concept, type, relation, skill, `--dry-run`, `--yes`, empty) and spawns nothing | `spec-goal/readonly_spec.lua` | module not found |
| 6b | Driving every entry point and action (`:Hali find`, `:Telescope hali find`, all six keys on editable, non-editable, Missing and launchable Resources, the error envelope) leaves an argv log in which every line is exactly `find\t--json\t--limit\t<max_results>` | `readonly_spec.lua` | E492 |
| 6c | Process spawning only in `lua/hali/cli.lua` and `vim.ui.open` only in `lua/hali/open.lua` (scan of `lua/**/*.lua` and `plugin/*.lua` for `vim.system`, `fn.system`, `systemlist`, `jobstart`, `termopen`, `io.popen`, `os.execute`, `uv.spawn`, `loop.spawn`, `vim.ui.open`; assert `lua/hali/cli.lua` exists and contains `vim.system`) | `readonly_spec.lua` | `lua/hali/cli.lua: No such file` |
| 7 | (security A1) `scripts/lua-test.sh` rejects `LUA_SPECS` that is not `^[A-Za-z0-9._/-]+$` or not an existing directory (backtick and `]]..os.execute(...)..[[` injections, `%`, `#`, `$`, `~`, space, `nope`) with exit 2 and creates nothing; a valid directory, the default and an empty directory still exit 0 | `.goal/checks/06-lua-test-args.sh` | exit 0 / exit 124 instead of 2; the injected files `p1`, `p2` are created |
| 8 | (security A2) a record whose `path` does not start with `/` (`+!touch x`, `++opt`, `https://...`, `file:///...`, `relative/x`, `-x`) is refused with a WARN by every action incl. yank: no buffer, no Ex command, no `vim.ui.open`, no register write | `open_spec.lua` ("a path that is not absolute") | the action runs (buffer, opener call, yank INFO) |
| 9 | (security A3) the launchable check trims, drops `;params` and lower-cases; the list gains `application/x-sh`, `text/x-sh`, `text/x-shellscript`, `application/x-msdos-program`, `application/x-ms-ne-executable`, `application/x-java-jnlp-file`, `application/vnd.flatpak{,.ref,.repo}`, `application/vnd.debian.binary-package`, `application/x-rpm`, `application/vnd.snap`, `application/x-mswinurl`; `application/pdf` and `application/x-desktops` still open; a JSON-null `media_type` raises nothing | `open_spec.lua` ("normalises the media type") | `" application/x-desktop"` reaches `vim.ui.open`; `vim.NIL:lower()` raises |
| 10 | (reviewer 3) `vim.ui.open` gets `vim.uri_from_fname(path)`, so `$HOME` in a path is not env-expanded | `open_spec.lua` ("the argument of vim.ui.open" and the updated 4c/4d/4g assertions) | the stub receives the raw path |
| 11 | (reviewer 5) `<C-o>` and `<C-y>` work with the prompt in normal mode | `open_spec.lua` ("in the picker's normal mode") | `<C-o>`: URI form (row 10); `<C-y>` already passes (guard) |
| 12 | (reviewer 6) `home_relative`: HOME with a trailing slash, HOME=`/`, HOME unset or empty, HOME equal to the path | `entry_spec.lua` | already passes (guard; the implementer handled it) |
| 13 | (reviewer 7, security A8) stderr cap does not split a UTF-8 character; empty stderr leaves no trailing space; envelope `message`, `suggested_fix`, `suggested_command` capped at 500 characters with `…` | `cli_spec.lua` ("the shape of error text") | message cut inside `é`; trailing space; no cap on the envelope fields |
| 14 | (security A9) the spawn-pattern scan also rejects `nvim_call_function`, `vim.fn["system"]`, `vim.fn['system']`, `vim.cmd("!`, `vim.cmd('!`, `vim.cmd.terminal`, `:terminal`, `nvim_exec2`, `nvim_exec(`, `nvim_command("!` outside `cli.lua` | `readonly_spec.lua` (6c) | already passes (guard: current code uses none) |
| 15 | (security A4) every `actions/checkout` step sets `persist-credentials: false` | `.goal/checks/04-ci-wiring.sh` | 3 checkout steps without it |
| 16 | (reviewer 2) a failed fetch in `scripts/lua-deps.sh` leaves no `.deps/<x>`, and a retry is not blocked (URLs redirected with `GIT_CONFIG_COUNT` `url.<base>.insteadOf` in a throwaway repo; no override in the script, none needed) | `.goal/checks/07-lua-deps-failure.sh` | `.deps/plenary.nvim` left behind; retry: "exists but is not at ... remove it and retry" |
| 17 | (reviewer 9) spec §12's `lua/hali/` line lists `init`, `config`, `cli`, `entry`, `open`, `pickers` | `.goal/checks/05-docs.sh` | line lists only `init, cli, pickers, card, health` |

## Make and CI (implementer)

Makefile: `STYLUA_VERSION := 2.6.0`; `stylua` (format, in `static`) and `stylua-check` (in `static-check`) over `git ls-files -z '*.lua'` after a version guard; `PLENARY_REV` and `TELESCOPE_REV` as above; `lua-deps` (fetch by SHA into `.deps/`, verify with `git rev-parse HEAD`); `lua-test: lua-deps` then `scripts/lua-test.sh` (`nvim --headless --noplugin -u spec/minimal_init.lua -c "PlenaryBustedDirectory $LUA_SPECS {minimal_init=..., sequential=true}"`, temporary XDG dirs, exits non-zero when any spec fails; variables exported, never spliced into the command line); `.deps/` in `.gitignore`. CI (`static-check.yml`): workflow-level `permissions: contents: read`; `cargo install stylua --locked --version 2.6.0` in the static-check job; a new `lua-test` job (pinned checkout, a Neovim setup action pinned by 40-hex SHA at v0.12.3, then `make lua-test`; no cache, no secrets). Docs: AGENTS.md (drop "`make lua-test` arrives with its ticket"; note `lua-test` needs nvim 0.12 and fetches pinned deps into `.deps/`), spec §13.2 row, spec §5.3 sentence.

## Order of work

1. Test-author (`goal:` commits): harness, specs, snapshot, `.stylua.toml`, the Makefile `GOAL_*` lines, the checks.
2. Implementer: Makefile `stylua*` and `lua-*` targets and `scripts/lua-test.sh`; then `config`, `cli`, `entry`, `open`, `pickers`, the extension and `plugin/hali.lua`; then CI and docs.

## Risks

Headless flakiness (use `sequential=true`, a 60 s per-file timeout, `vim.wait` on conditions only, `feedkeys` mode `"x"`); plenary/telescope drift (pinned by SHA, bumped by hand: Dependabot cannot see them, note it in AGENTS.md); Neovim version skew (local 0.12.3, CI pinned to 0.12.3); `make static` now needs stylua on every contributor machine including the pre-commit hook; `<C-o>`/`<C-y>` may shadow a user's Telescope mappings inside this picker only; the launchable list is a denylist.

## Security (required security-reviewer)

Actions pinned by SHA, `permissions: contents: read`, no secrets, no `pull_request_target`, no cache; supply chain of the pinned plenary/telescope clones (checked after checkout; dev and CI only) and of the Neovim setup action and stylua; paths from CLI JSON reach `vim.ui.open` and Ex commands (#185, structured non-magic Ex); never mutating (allow-list, argv-log test, source scan); notifications cap CLI stderr at 500 characters.

Not cross-cutting (a self-contained subsystem; one Rust test line): sonnet for implementer and reviewer, opus after a round with no progress.
