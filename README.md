# hali

A user-wide Linux CLI that keeps a local, standards-based ontology (RDF, SKOS, OWL 2, SHACL) describing your files **in place**, plus a read-only Neovim/Telescope finder that opens text files in a buffer and everything else with the OS opener. Local AI agents use the same CLI.

**Status:** pre-implementation. The v1 spec is in [`docs/spec.md`](docs/spec.md).

## What it will do

```sh
hali scan ~/Documents --dry-run                 # see what would be cataloged
hali concept add "linked data" --broader "semantic web"
hali add ~/papers/ldp.pdf --type Paper --tag "linked data"
hali find --tag "semantic web" --json           # matches narrower concepts too
hali query 'SELECT ?t WHERE { ?r <http://purl.org/dc/terms/title> ?t }'
```

In Neovim: `:Hali find` (a picker whose preview shows a text file's contents, or else the Resource's metadata card), `:Hali concepts` and `:Hali types` (the Concept or Type tree, then the Resources of the one you pick), `:Hali related` (the Resources related to the current buffer's, with each relation's direction and id) and `:Hali info` (the current buffer's metadata card in a float).

## Docs

- [Specification](docs/spec.md)
- [Agent usage guide](docs/agent-usage.md) (also `hali help agents`)
- [How to back up and restore your data](docs/how-to/backup-and-restore.md)
- [Bootstrap script](scripts/bootstrap.sh): seeds your store with the four Divio document Types and a first Concept
- [Glossary](GLOSSARY.md)
- [Architecture decisions](docs/adr/)
- [Contributor and agent guide](AGENTS.md)

## Install

On x86_64 Linux, from a GitHub release (the first is `v0.1.0`), with the [`gh`](https://cli.github.com/) CLI (spec §13.5):

```sh
gh release download -R natemarks/hali -p 'hali-*-x86_64-linux.tar.gz' -p SHA256SUMS \
  && sha256sum -c --ignore-missing SHA256SUMS && tar xzf hali-*.tar.gz && ./hali-*/install.sh
```

`install.sh` installs `hali` into `~/.local/bin`, the man page and the bash, zsh and fish completions (spec §4), and runs `hali skill install` when `~/.claude` exists and `hali skill --help` succeeds. It needs no root, so do not run it with `sudo` or as root with your own `HOME`: it installs into the `HOME` of whoever runs it. From a checkout, `make install` builds and installs the same files.

### The Neovim plugin

hali.nvim needs Neovim 0.12 or later and the `hali` CLI on `$PATH` (or `require("hali").setup({ cmd = "/path/to/hali" })`). [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim) is optional: with it the pickers are fuzzy Telescope pickers with previews; without it they are `vim.ui.select` menus with no preview, and choosing a Resource opens a second menu of its actions (open, open in a vertical split, open in a split, open in a tab, open with the system opener, yank the path). nvim-web-devicons adds file icons to the Telescope entries.

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ "natemarks/hali", version = "*" }
```

With Neovim 0.12's `vim.pack`:

```lua
vim.pack.add({ { src = "https://github.com/natemarks/hali", version = vim.version.range("0.x") } })
```

Both follow the `v0.x` release tags, so they resolve once a `v0.x` release tag exists. The plugin's `lazy.lua` makes lazy.nvim call `setup({})` and lists Telescope as an optional dependency. Run `:checkhealth hali` to check Neovim, the `hali` CLI (it runs `hali describe --json` and checks its `schema_version`) and the optional plugins; `:help hali` is the full manual.

The plugin sets no default keymaps. These are suggestions, under a `<leader>o` group named `[O]ntology` for which-key:

```lua
vim.keymap.set("n", "<leader>of", "<cmd>Hali find<cr>", { desc = "[O]ntology [F]ind" })
vim.keymap.set("n", "<leader>oc", "<cmd>Hali concepts<cr>", { desc = "[O]ntology [C]oncepts" })
vim.keymap.set("n", "<leader>ot", "<cmd>Hali types<cr>", { desc = "[O]ntology [T]ypes" })
vim.keymap.set("n", "<leader>or", "<cmd>Hali related<cr>", { desc = "[O]ntology [R]elated" })
vim.keymap.set("n", "<leader>oi", "<cmd>Hali info<cr>", { desc = "[O]ntology [I]nfo" })
require("which-key").add({ { "<leader>o", group = "[O]ntology" } }) -- with which-key.nvim
```

The plugin is read-only: it runs only `hali describe`, `hali find` and `hali show`, and never `hali add`.

## License

Licensed under either of [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), at your option.

## Background

The design was worked out on a wayfinder map in [`natemarks/mcp-local-notes`](https://github.com/natemarks/mcp-local-notes/issues/48), hali's predecessor.
