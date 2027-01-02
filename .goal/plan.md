# Plan: #239 write down when schema_version changes

Contract: the issue body ("Contract wording").

## Approach
Docs plus one plugin spec. Files: docs/spec.md (§9.3, and the §10 `schema_version` bullet), AGENTS.md (JSON-contract rule), docs/agent-usage.md, skill/SKILL.md (under 200 lines), doc/hali.txt §7, ROADMAP.md (all three #239 mentions; "Last updated: 2027-01-02, against 134 open issues").
AGENTS.md line: "**The JSON output is a contract** for Neovim and agents (spec §9.3). Adding a key keeps `schema_version`; removing or changing one bumps it. Either way, update `hali schema` and the snapshots that the plugin tests consume."

Check scripts pin exact phrases, listed under "Required phrases".

The plugin already ignores unknown keys, so the Lua spec passes on arrival (a regression pin); the goal's red comes from the doc checks. No product code changes. Security: not sensitive.

## Goal map
| # | Criterion | Checks | Expected failure today |
|---|---|---|---|
| 1 | §9.3 states the rule | `.goal/checks/02-spec-rule.sh` | every §9.3 phrase missing |
| 2 | AGENTS.md agrees, old sentence gone | `.goal/checks/03-agents-rule.sh` | new line missing, old sentence present |
| 3 | §10 and doc/hali.txt explain the exact-version check | `.goal/checks/04-plugin-docs.sh` | four phrases missing |
| 4 | agent-usage and SKILL say ignore unknown keys | `.goal/checks/05-agent-docs.sh` | two phrases missing in each file |
| 5 | plugin accepts extra keys at every level (describe, find, show) | `spec-goal/unknown_keys_spec.lua`, run by `.goal/checks/01-lua-goal.sh` | none: passes on arrival (regression pin) |
| 6 | error envelope with extra keys still shown | same spec | none: passes on arrival (regression pin) |
| 7 | roadmap | `.goal/checks/06-roadmap.sh` | `#239` still listed, count says 135 |

Settle: `make goal-settle` moves `spec-goal/unknown_keys_spec.lua` to `spec/` (`GOAL_TAG_PATHS := spec-goal`, `GOAL_SETTLE_MV := s#^spec-goal/#spec/#`, already in the Makefile) and deletes `.goal/`.

## Required phrases
Matched as fixed, case-sensitive strings after joining lines, collapsing spaces and removing `**` (the AGENTS.md line is matched as a whole line, `**` included).

`docs/spec.md`, inside `### 9.3 Output`:
- No bump: a new key anywhere in a `--json` payload or error envelope, a new command, a new error `rule`, a new `reason` in an error's `details`.
- Bump: a key removed or renamed; its JSON type changed (including becoming nullable); an always-present key may now be absent; a value's meaning or unit changes; a new enum value in a success payload.
- Consumers ignore unknown keys and handle an unknown `rule` through `message` and `suggested_command`.
- `hali schema` describes exactly the running binary's output
- validate against the same binary's schema
- Schemas stay closed.
- `hali query` results are outside this rule.

`AGENTS.md`: the line given under "Approach"; the text `Changing its shape means bumping` is gone.

`docs/spec.md` §10, inside the bullet starting `- **`schema_version`:**`:
- Adding a key keeps `schema_version` (§9.3) and the plugin ignores unknown keys
- a higher `schema_version` means a breaking change

`doc/hali.txt`, section 7 (Health):
- Adding a key keeps `schema_version` and the plugin ignores unknown keys
- a higher `schema_version` means a breaking change

`docs/agent-usage.md` and `skill/SKILL.md` (each; SKILL.md under 200 lines):
- Ignore unknown keys
- Adding a key keeps `schema_version`; removing or changing one bumps it

`ROADMAP.md`: no `#239`; a line starting `Last updated: 2027-01-02, against 134 open issues.`
