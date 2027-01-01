# hali roadmap

Last updated: 2027-01-01, against 139 open issues. The issue tracker is the source of truth for each item; this file groups and orders them. Version numbers are targets, not promises.

## Where things stand

v0.2.0 is released. The four "safe to rely on" bugs (#163, #164, #159, #98) are merged and wait for a 0.2.1 release.

## Order of work

| Order | Milestone | Goal | Issues |
|---|---|---|---|
| 1 | **0.2.1** | Ship the merged fixes | release only |
| 2 | **0.3 Daily use** | Remove the friction met in everyday use | #229 #230 #231 #114 #190 #78 #77 #152 #140 |
| 3 | **0.4 Find and describe** | Find and reuse metadata | #239 first, then the new features below |
| 4 | **0.5 Larger collections** | Stay quick and bounded as the catalog grows | #157 #60 #48 #143 #200 #111 |
| 5 | **0.6 AI agents** | Know which agent changed what | #238 #175 #173 #172 #174 #59 |
| Ongoing | Hardening and cleanup | Taken in small batches, by group | the rest |

### Why this order

1. **0.2.1** costs only a release, and the fixes protect your data.
2. **Daily use:** #229–#231 are small plugin fixes (#229 and #230 are ready for an agent). #114 stops one bad file aborting `refresh --all`. #190 reports mistyped config keys, which are silently ignored today. #152 stops hali cataloging its own store. #140 stops a scan hanging on an endless file.
3. **Find and describe:** most of what was missed in real use is here. #239 comes first because it decides whether adding a JSON key bumps `schema_version`, and most of these features add keys.
4. **Larger collections:** worth doing when the catalog reaches thousands of Resources. Pruning 4,000 Resources took about 47 s when #157 was filed.
5. **AI agents:** worth doing when agents start writing to the store regularly. #238 needs a person.

### Bring forward if this applies to you

| If you | Then do first |
|---|---|
| share the store through git | #111 #115 #151 #199 |
| share the machine with other users | #133 #134 #202 #214 #215 #237 #168 |
| keep files on network or FUSE mounts | #236 #149 #184 |
| let agents run `hali query` unattended | #177 #178 |
| hand-edit `extensions.ttl` | #38 #44 #45 #88 #99 #158 |

## New features

### Found while using hali (not filed as issues yet)

| Feature | Milestone | Note |
|---|---|---|
| Descriptions for Types and Concepts | 0.4 | Says what each one is for, so the right one gets reused |
| Search the vocabulary by partial text | 0.4 | `concept list` prints everything today |
| Tab completion of Type and Concept names | 0.4 | |
| Catalog links (for example SharePoint URLs) without stub files | 0.5 | A design change: a Resource is always a local file today. Discuss before code |
| Assign Types and tags during `scan` | 0.5 | |
| A status field instead of the `todo` tag | later | |

### Deferred by the spec (§17), unscheduled

| Area | Items |
|---|---|
| Release | CI release on tag, static musl build, `.deb`, crates.io |
| Search | full-text or semantic search, excerpts for agents, live-query picker |
| Model | `dcat:Dataset` work layer, more Concept schemes, per-command activity log (#172), `infer` |
| CLI | `hali open`, templates for `hali new` |
| Plugin | create Resources and edit metadata from Neovim |
| Integrations | Claude plugin for the skill, `llms.txt` |
| Sync | across machines |

## All open issues by area

| Area | What it covers | Issues |
|---|---|---|
| Neovim plugin | Safe display, missing/editable handling, previews, install test | #229 #230 #231 #232 #233 #236 |
| Vocabulary and relations | Label rules, slugs, Type and Concept consistency, suggestions, relation kinds | #37 #38 #72 #75 #76 #79 #86 #88 #90 #91 #93 #96 #97 #99 #100 #103 #234 |
| Validation and store format | SHACL shapes and crashes, blank nodes, dangling data | #39 #44 #45 #46 #47 #58 #82 #101 #102 #104 #105 #151 #158 |
| Add, edit, find, forget, refresh | Command behaviour and error order | #57 #64 #65 #69 #70 #77 #78 #83 #111 #113 #114 |
| Scan and relink | Ignore files, walk bounds, root and state dir safety | #133 #134 #135 #136 #141 #142 #144 #148 #149 #150 #153 #160 #161 #165 #166 #167 #168 |
| Reading files and media types | Bounded and race-free reads, MIME database | #62 #66 #115 #140 #184 #186 #187 #188 #189 |
| Store, data dir and locking | Permissions, lock fairness, publish safety | #108 #152 #199 #201 #202 #203 #204 #205 #206 |
| `hali query` | Memory and depth bounds, result details | #177 #178 #179 #180 #181 #182 #213 |
| `hali new` | Race, permissions, path edge cases | #214 #215 #216 #217 |
| Output, errors, help and schema | Escaping, error envelope, JSON schemas, `schema_version` | #52 #53 #61 #84 #87 #92 #94 #107 #109 #118 #119 #120 #121 #124 #125 #126 #129 #130 #239 |
| Agents and skill | Agent attribution and identity, skill permissions | #59 #172 #173 #174 #175 #237 #238 |
| Config and install | Config warnings, `make install`, completions, hooks | #190 #192 #193 #194 #195 #196 #197 |
| Scale and performance | Cost per mutation, large scans, long lock holds | #48 #60 #143 #157 #200 |
| Build, tests and dependencies | Permanent guards, test gaps, audit notes | #40 #41 #42 #51 #63 #67 #81 #145 |

## Keeping this current

- A PR that closes an issue removes it from this file.
- A new issue is added to its area, and to a milestone if it has one.
- Update the date and count above with each change.
- Check the list against the tracker: `gh issue list --state open --limit 500 --json number`.
