# Plan for #30: Neovim plugin, previews, metadata card and `:Hali info`

Approved by standing instruction on 2026-11-29 (unattended run for #27-#32), with all planner defaults. The contract (decisions 1-16, acceptance criteria 1-9, out of scope, security) is the "Groomed contract" section of issue #30; read it first. **Stacked on PR #225 (issue #29, branch 29-neovim-find-picker)**: the plugin skeleton (`plugin/hali.lua`, `lua/hali/{init,config,cli,entry,open,pickers}.lua`, `lua/telescope/_extensions/hali.lua`), `spec/` (helpers, the fake `hali`, 7 spec files), `make lua-test`, `make lua-deps` and stylua 2.6.0 already exist here. Decision 1 is flagged for the maintainer (no Telescope file previewer; spec §10.3 changes).

## Facts verified by the planner

- `hali show --json -- <ref>` works for a UUID and for an absolute path; `hali show --json -dash.txt` is a usage error (exit 2), so the argv is always `show --json -- <ref>`. A path that is not cataloged gives exit 1 `UNKNOWN_RESOURCE` (`details {"ref"}`, `suggested_command: null`), also for a missing path, a FIFO, a directory or an empty ref. `show` on a Missing Resource's old path still returns the record (`missing:true`). The CLI resolves symlinks; the plugin does not. In the `show` schema `catalog_record`, `issued`, `modified`, `attributed_to` and `attributed_to.name` can all be null.
- Headless Neovim is 80x24 and Telescope's horizontal layout turns the preview off below 120 columns, so the existing `spec/` suite never calls `define_preview` and stays green. At 200x50 a custom `previewers.new_buffer_previewer` previews and `picker.previewer.state.bufnr` holds the preview buffer: new specs widen the screen and `H.reset` restores 80x24.
- `nvim_buf_set_lines` raises "item contains newlines" for a string holding `\n`: sanitising is required.
- Telescope's own file previewer (pinned rev 7d324792) runs a shell command from the file name (see issue decision 1): never use `conf.file_previewer`, `buffer_previewer_maker`, `file_maker` or `vim_buffer_cat`.
- `vim.uv.constants` has `O_NONBLOCK` but no `O_NOFOLLOW`/`O_CLOEXEC`. The portable safe read is: `fs_lstat` type `file` → `fs_open(O_RDONLY|O_NONBLOCK)` → `fs_fstat` type `file` with the same dev and ino → read at most the cap → close.
- `spec/fixtures/hali` serves one golden per process environment (`HALI_FAKE_STDOUT`/`STDERR`/`EXIT`); a picker session calls both `find` and `show <id>`, so it needs argv routing.
- `goal-settle.sh` does `git mv spec-goal/X spec/X`, which fails if `spec/X` exists: new goal spec files need new names.
- Goldens that exist: `cli_resource__show_json` (editable, present, attributed to `user`), `cli_relation__show_relations_json` (Missing, Type `Note`, 4 relations `out`/`in`, `attributed_to: null`). Missing: a Stale `show`, a non-editable `show`, an `UNKNOWN_RESOURCE` envelope.

## Seams

`require("hali.cli").run(args, on_done)` (gains `on_done(err, data, envelope)`, returns the `vim.system` handle or nil); `require("hali.card").render(resource, opts) -> lines, highlights` (opts: `pending`, `error`, `note`) and `card.apply(bufnr, lines, highlights)`; `require("hali.text").sanitize(s)` and `.shell_quote(s)`; the Telescope picker through `:Hali find` with the screen widened to 200x50; `:Hali info` in a real buffer (float window/buffer, notifications, argv log); the fake's argv log (`HALI_FAKE_LOG`); a source scan of `lua/**/*.lua` and `plugin/*.lua`; `tests/schema_contract.rs` (in `make unit`) for the new goldens.

## Goal map

Goal specs go in `spec-goal/` (the Makefile's `GOAL_TAG_PATHS := spec-goal` and `GOAL_SETTLE_MV` already exist from #29; checks in `.goal/checks/NN-*.sh`, deleted at settle). Local runs: `export HALI_PLENARY_DIR=$HOME/.local/share/nvim/lazy/plenary.nvim HALI_TELESCOPE_DIR=$HOME/.local/share/nvim/lazy/telescope.nvim`, then `make lua-test LUA_SPECS=spec-goal`.

| # | Criterion | Check | Expected failure today |
|---|---|---|---|
| 1a | `cli.run({"show", ref})` spawns exactly `<cmd…>\tshow\t--json\t--\t<ref>` (string and list `cmd`; ref `-x` after `--`) and gives `(nil, data)` | `spec-goal/cli_show_spec.lua` | refused with "only runs find, not show" |
| 1b | `show` without a ref, with `""`, a number or extra args, `find` with extra args, and every other subcommand are refused, nothing spawned, the message names find and show | `cli_show_spec.lua` | the message lacks "show" |
| 1c | `show` failures: envelope gives `(text, nil, envelope)` with `envelope.error.rule`; non-JSON stderr, timeout ("show timed out"), missing binary, stdout without `resource` ("not a show result") | `cli_show_spec.lua` | refused before spawning |
| 2a | Card for `cli_resource__show_json`: `Types       —`, `Tags        —`, `Media type  text/plain`, `Size        6 B`, `Modified    2026-10-20T14:02:11Z`, `Path        /TMP/files/notes.txt`, `Id`, `Relations   none`, catalog record with `Attributed  user`; label highlights | `spec-goal/card_spec.lua` | `module 'hali.card' not found` |
| 2b | Card for `cli_relation__show_relations_json`: `[missing]` (`HaliMissing`), the Missing hint with `hali relink`, `Types       Note`, `Relations (4)` with `->`/`<-`, relation ids, titles and `[missing]` in CLI order, `Attributed  —` | `card_spec.lua` | module not found |
| 2c | Stale card: `[stale]` and `hali refresh <id>` (new golden `cli_resource__show_json_stale`) | `card_spec.lua` | module not found |
| 2d | Non-editable card: `Media type  text/markdown  ↗ opens with the system opener` (new golden `cli_open__show_readme_json`) | `card_spec.lua` | module not found |
| 2e | `catalog_record` null gives `Catalog record  —`; null name shows the id; 60 relations give 50 lines and `… and 10 more`; 482113 gives `470.8 KiB (482113 B)` | `card_spec.lua` | module not found |
| 2f | Sanitising: a title, tag label, path and relation title holding `\n`, ESC`[31m`, U+202E, U+2028, U+200B, DEL, U+0085 render as `\u{…}`; ZWJ is kept; no line holds `\n`; `card.apply` succeeds | `card_spec.lua` | module not found |
| 2g | `render(find_record, {pending=true})` gives `Relations   loading…` and `Catalog record  loading…`; `opts.note` is line 1 (title line 2); `opts.error` is drawn inline (`unavailable`, `HaliCardError`) in place of `loading…`; `card.apply` replaces lines and highlights | `card_spec.lua` | module not found |
| 2h | `hali.text`: `sanitize` escapes each §9.3 character as lowercase `\u{hex}` (ZWJ/ZWNJ kept, non-strings give `—`), `shell_quote` is bare for `^[A-Za-z0-9._/-]+$`, else single-quoted with `'\''` | `card_spec.lua` | module not found |
| 3a | An editable, present Resource (synthetic record over a tmp `.md` file) previews its lines; the argv log is `{FIND_LINE}` only | `spec-goal/preview_spec.lua` (wide picker) | `previewer=false`: no preview buffer |
| 3b | Non-editable (README in `cli_open__find_open_config_json`, `show` routed to `cli_open__show_readme_json`) previews the card; argv has `show\t--json\t--\t<README id>` | `preview_spec.lua` | no preview buffer |
| 3c | Missing (synthetic `missing=true` over an existing file holding `SECRET`; also `dog doc` in `cli_find__find_tag_json` routed to the relations golden) previews the card and never `SECRET` | `preview_spec.lua` | no preview buffer |
| 3d | A 300 KiB editable file shows at most 256 KiB and `… preview stops at 256 KiB`; a file with a NUL byte gives the card with `Not previewed: binary content` | `preview_spec.lua` | no preview buffer |
| 3e | FIFO (no writer), `/dev/zero`, a directory and a symlink to a readable file each give the card with their reason within 2 s, and Neovim stays responsive | `preview_spec.lua` | no preview buffer |
| 3f | Paths `relative/x`, `~/x` and `$HOME/x` (a `SECRET` file at `$HOME/x`) give `Not previewed: not an absolute path`; an absolute `/tmp/d/$HOME` file is read literally | `preview_spec.lua` | no preview buffer |
| 3g | With `show` sleeping 0.3 s the card shows `loading…` first, then the `show` data; selecting A, B, A spawns `show A` once | `preview_spec.lua` | no preview buffer |
| 3h | Cancel: A sleeps 1 s, move to B: B's card appears and A's result is never drawn or cached as an error; reselecting A spawns again and draws A | `preview_spec.lua` | no preview buffer |
| 3i | A `show` envelope in the preview is drawn inline (`HaliCardError`, `unavailable`); no ERROR notification | `preview_spec.lua` | no preview buffer |
| 3j | Closing the picker while `show` is pending: no notification, `v:errmsg` empty, no window left | `preview_spec.lua` | no preview buffer |
| 3k | A path holding ``"`touch PWNED`"``, `$(…)`, `%#|` and spaces is read literally; nothing but the `find` process starts | `preview_spec.lua` | no preview buffer |
| 4a | `:Hali info` on a cataloged buffer opens one focused read-only float (nofile, nomodifiable, border) with the card; argv `show\t--json\t--\t<abs path>`; `q` and `<Esc>` close it; a second `:Hali info` replaces it | `spec-goal/info_spec.lua` | ERROR `hali: usage: :Hali find`, no float |
| 4b | Not cataloged (`cli_resource__show_unknown_resource_json_envelope`, exit 1): INFO with exactly `hali add '/…/a b'\''s.txt'` and `hali add /…/notes.txt`; no float; no `add` in the argv log | `info_spec.lua` | usage ERROR |
| 4c | A path with a newline gives no command and a sanitised path in the notification | `info_spec.lua` | usage ERROR |
| 4d | `:enew` (empty name), a named `buftype=nofile` buffer, `:help`, and a buffer named `oil:///tmp/x` each WARN and spawn nothing | `info_spec.lua` | ERROR, not WARN |
| 4e | `cli_lock__store_locked_json_envelope` (exit 3) gives the ERROR as in #29, no float | `info_spec.lua` | text "usage" |
| 4f | A symlinked buffer path is passed as is; the command returns before `show` answers (sleep 0.3) | `info_spec.lua` | usage ERROR |
| 4g | `:Hali` completion includes `info` | `info_spec.lua` | `info` absent |
| 5a | Never runs `hali add`: on a wide screen, every entry of `cli_open__find_open_config_json` and `cli_find__find_tag_json` is selected, all six keys are pressed, `:Hali info` runs on cataloged, uncataloged and non-file buffers, and the envelopes are served; every log line is `FIND_LINE` or `show\t--json\t--\t<served id or info path>`; none starts with `add` | `spec-goal/readonly_show_spec.lua` | the `show` lines are missing |
| 5b | No Lua file names `buffer_previewer_maker`, `file_previewer`, `file_maker` or `vim_buffer_cat`; `card.lua` and `info.lua` exist and do not require `telescope` | `readonly_show_spec.lua` | `lua/hali/card.lua is missing` |
| 6a | The new goldens come from the real CLI and pass schema validation | `tests/schema_contract.rs` with the two stdout goldens mapped to `show` (the envelope maps to `error` automatically) | fixture, green on arrival |
| 6b | The fake serves a golden per argv (route by subcommand and last argument, `*` wildcard), falling back to `HALI_FAKE_*` | exercised by 3b, 3g, 4a, 4b | — |
| 7 | The #29 suite still passes (`spec/` at 80 columns) | `.goal/checks/02-lua-suite.sh` (`make lua-test`) | green today (guard) |
| 8 | The goal specs pass | `.goal/checks/01-lua-goal.sh` (per-file Failed 0 / Errors 0, 7 files) | `Failed : n` > 0 |
| 9 | Spec text matches: §12 `lua/hali/` lists `card, preview, info, text` and only `health planned (#32)`; §10.3's preview sentence names the bounded read and drops "Telescope's file previewer"; §10.4 Calls names `hali show --json -- <id or path>` | `.goal/checks/03-docs.sh` (grep `docs/spec.md`) | grep finds `card, health planned (#30, #32)` and `(Telescope's file previewer)` |
| 10 | (S1) A path with a backslash gets no `hali add` command in `:Hali info` (sanitised path, "by hand" text); a path with `'` but no backslash still round-trips through `sh` | `spec-goal/hardening_spec.lua` | the note holds `hali add '…'` |
| 11 | (S4) A NUL in an envelope field: `cli.run` calls `on_done` with `hali: a\u{0}b`; the preview draws `unavailable` inline and a reselect asks again; `:Hali info` gives the ERROR notification | `hardening_spec.lua`, `spec-goal/preview_hardening_spec.lua` | `on_done` never called (E976 in `strchars`) |
| 12 | (S5) A record path with a NUL is not previewed and the file before the NUL is not read | `preview_hardening_spec.lua` | the preview shows `SECRET` |
| 13 | (S7, R3) Title and tags lines cut at 120 characters with `…`, after sanitising, on a character boundary; `[missing]`/`[stale]` within 140 columns; the info float has `wrap=false` and a row per line | `hardening_spec.lua`, `preview_hardening_spec.lua` | lines are 200+ characters; `wrap` is true |
| 14 | (S2) `preview.lua` opens with `O_NOCTTY` and `O_NONBLOCK` (source scan) | `preview_hardening_spec.lua` | no `O_NOCTTY` |
| 15 | (S6, R5) 256 KiB exactly: no marker; +1 byte: 256 KiB and the marker; a cut inside a 2, 3 or 4-byte character lands on a character boundary; a file that grew after `fstat` (stubbed size) still gets the marker. A regular file cannot grow during the read deterministically, so growth is simulated by a stub of `uv.fs_fstat` | `preview_hardening_spec.lua` | partial bytes before the marker; no marker with a stale size |
| 16 | (R1) The in-flight `show` is killed on a selection change and on picker close (the fake's `HALI_FAKE_DONE` file is written only when its sleep ends; dropping `handle:kill` fails both, mutation-checked) | `preview_hardening_spec.lua` | guard: green today |
| 17 | (R2) A late failing or succeeding read of A does not kill B's `show` nor draw A (reads held by a stub of `uv.fs_read`); a second picker starts with an empty cache (trivially true while the cache is per `new()` closure) | `preview_hardening_spec.lua` | guard: green today |
| 18 | (R4) `:Hali info` with `show` sleeping 0.5 s, then `:enew` or `:new`: no float, focus kept; the not-cataloged INFO and the ERROR notifications are still delivered | `hardening_spec.lua` | float opens (focus stolen); the two notification cases are guards |
| 19 | (R7) README names only `:Hali find` and `:Hali info` and mentions the preview and the metadata card | `.goal/checks/03-docs.sh` | README names concepts, types, related |
| 20 | (R8) Spec §10.3 documents the `:Hali info` float: `q`, `<Esc>`, rounded border, 50 relations, `loading…`, `unavailable`, `15 s` | `.goal/checks/03-docs.sh` | none of them is in §10.3 |
| 21 | (S8) `text.shell_quote("-x")` is `'-x'`; a plain absolute path stays bare | `hardening_spec.lua` | `-x` bare |

## Approach

**Test-author (`goal:` commits; every goal-owned path outside `.goal/` goes in `.goal/locked`).**
1. Goldens through existing tests, all from the real CLI: `tests/cli_resource.rs::show_computes_missing_and_stale_from_stat_only` gains `snapshot_stdout("cli_resource__show_json_stale", …)` at the first stale step; `tests/cli_resource.rs::unknown_resource` gains a `snapshot_stderr` helper (copy it from `tests/cli_relation.rs`) and snapshots `cli_resource__show_unknown_resource_json_envelope` for `other.txt`; `tests/cli_open.rs::find_open_config_json` snapshots `show --json` of README as `cli_open__show_readme_json`; map the two stdout goldens to `"show"` in `tests/schema_contract.rs` `STDOUT_GOLDENS`; review with `make unit-update-golden`, then lock the three `.snap` files and the three `.rs` files.
2. `spec/fixtures/hali`: an optional `HALI_FAKE_ROUTES` file, one tab-separated line per route (`sub`, `last-arg or *`, `stdout file or -`, `stderr file or -`, `exit`, `sleep`); POSIX, shellcheck-clean; make `sleep` cheap to kill (`exec`, or a short sleep in a subshell).
3. `spec/helpers.lua`: `H.route{sub, ref, stdout|stderr|…}`, `H.wide()` (200x50, restored in `reset`), `H.wait_preview(picker, pattern)`, `H.hali_float()`, `H.show_line(ref)`.
4. The five `spec-goal/*_spec.lua` files and checks 01-03. Rename the first test in `spec/readonly_spec.lua` to "…but find and show" (it stays green) and lock it. Format everything with stylua 2.6.0.

**Implementer, in order.**
1. `lua/hali/text.lua`: `sanitize` and `shell_quote` (#31 reuses it).
2. `lua/hali/card.lua`: `render` and `apply`, the highlight groups, no Telescope (#31 and #32 reuse it).
3. `lua/hali/cli.lua`: a `BUILD` table per subcommand (`find` exactly `{ "find" }` giving `find --json --limit N`; `show` exactly `{ "show", <non-empty string> }` giving `show --json -- <ref>`); a `VALID` table per subcommand (`results` table / `resource` table); per-subcommand messages; `on_done(err, data, envelope)`; return the handle. (#31 adds `describe` and `find` filters.)
4. `lua/hali/info.lua` (no Telescope); `M.info` and `subcommands.info` in `init.lua`; usage text and header comment; the `desc` in `plugin/hali.lua`.
5. `lua/hali/preview.lua`: `new()` returns `previewers.new_buffer_previewer{ define_preview, teardown }` (Telescope required lazily); an async `vim.uv` read chain; a per-instance cache and in-flight handle; a guard on `self.state.bufnr == bufnr`, buffer validity and the current id before drawing. `lua/hali/pickers.lua` sets `previewer = require("hali.preview").new()` (#31's pickers get previews through `pickers.resources`).
6. Docs: `docs/spec.md` §10.3, §10.4, §12.

## Risks

Specs reach into Telescope internals (`previewer.state.bufnr`), which works at the pinned rev; async timing (use `vim.wait` on conditions only); a killed fake's `sleep` child keeps the pipe open, so `on_done` arrives late (it is ignored); highlighting of untrusted content (same as opening the file). Not cross-cutting: sonnet for implementer and reviewer, opus after a round with no progress (the async cache and cancellation state is subtle).

## Security

Recommended security-reviewer (opus) though no CLAUDE.md-listed path is touched: file contents named by store data are read; CLI strings go into buffers, float titles and notifications; a user-controlled path becomes a process argument; the Telescope previewer injection must be shown to be avoided. Mitigations: allow-list `{find, show}`, refs after `--`, no shell; no Telescope file previewer; absolute literal paths; lstat → nonblocking open → fstat with dev/ino compared → at most 256 KiB, never following a symlink or opening a FIFO or device; the §9.3 sanitiser everywhere; the `hali add` text is quoted and never run; error text capped at 500 characters as in #29. A follow-up should report the `file --mime-type` popen injection upstream to telescope.nvim.

## Goal-author notes (what the specs assume; the implementer must match or ask)

- `card.render(resource, opts)` returns `lines, highlights`; a highlight is `{ line = <0-based>, col_start = <byte>, col_end = <byte, exclusive>, group = <name> }`, all inside the lines. `opts`: `pending` (bool), `error` (string, may hold newlines), `note` (string: the whole first line, e.g. `Not previewed: binary content`). `card.apply(bufnr, lines, highlights)` replaces the buffer's lines and its earlier card highlights (extmarks with `hl_group`) and works on a modifiable buffer.
- Layout: title (plus `  [missing]` / `  [stale]`), the hint line (before `Types`), `Types`, `Tags`, `Media type`, `Size`, `Modified`, `Path`, `Id` (`%-12s` labels), blank, `Relations   none` or `Relations (n)` plus relation lines, blank, `Catalog record` plus indented `Id`/`Issued`/`Modified`/`Attributed` lines (or `Catalog record  —`). The two hints are the contract's text with the literal `<id>` / `<new path>`. A highlight on each of the seven labels starts at column 0; `HaliCardTitle` covers the title, `HaliMissing`/`HaliStale` the marker.
- `cli.run(args, on_done)` returns the `vim.system` handle (with `kill`) or nil when refused or when `vim.system` raised; `on_done(err, data, envelope)` is always called from the main loop, also on refusal. `data` is the whole decoded JSON (`data.resource` for show, `data.results` for find). Messages: `show timed out`, `show failed (exit N)`, `not a show result`, `not a find result`, `cannot run`, and for any other subcommand `find and show`.
- `:Hali info` float: `relative="editor"`, `style="minimal"`, rounded border, `nofile`, `bufhidden=wipe`, not modifiable, focused; `config.width`/`config.height` as in decision 7; the border title is the sanitised title (at most 60 characters); `q`, `<Esc>` and leaving the window close it; a second answer replaces an open float. The not-cataloged INFO message is exactly `hali: <path> is not cataloged. Catalog it with:\nhali add <quoted path>`; with a §9.3 character in the path it is `hali: <sanitised path> is not cataloged.` plus any text without `hali add`.
- The preview reuses a finished `show` per id, and a re-defined preview of the id whose first `show` already finished must not spawn again. The specs let a picker's first entry finish before they move (Telescope calls `define_preview` twice for it), so they do not ask for dedup of an in-flight request for the same id.
- Fake `hali`: `H.route{sub, ref, stdout|stderr|stdout_text|stderr_text|resource, exit, sleep}` appends to `HALI_FAKE_ROUTES` (first match wins; the fake's `sleep` is killable). Helpers `H.wide()`, `H.wait_preview(picker, text, {timeout, never})`, `H.preview_lines`, `H.hali_float(s)`, `H.wait_float`, `H.show_line`, `H.show_resource`, `H.watch_spawns` live in `spec/helpers.lua`. `H.reset` restores 80x24 only after closing pickers: Telescope errors when an open picker with a preview is resized twice.
- The throwaway implementation used to prove the specs can pass was kept outside the repo and is not committed.
- update: card_spec 2f fixture fits the tags-line cap (tag id and label no longer share one Tags line; count 11 plus a separate label render)
