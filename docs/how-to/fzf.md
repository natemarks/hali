# How to pick and act on Resources with fzf

Use [fzf](https://github.com/junegunn/fzf) to find a Resource from the shell, then open, inspect,
tag or forget it. No Neovim plugin needed.

**Tested with** hali 0.2.0, fzf 0.71.0 and bash, on Linux. The functions also need `jq`. They are
**not tested in zsh or fish**, and are written for bash (`read -d ''`, `bind -x`).

## One-liners

Good for typing by hand. `--limit` is there because `find` shows only 50 results by default.

```bash
# Pick a file and open it. If you press Esc, nothing is opened
f=$(hali find --limit 100000 --path-only | fzf) && "${EDITOR:-nvim}" "$f"

# The same, with a preview of the file. Prints the path you pick
hali find --limit 100000 --path-only | fzf --preview 'head -50 {}'

# Show titles only, print the path. find's text lines are: id <tab> title <tab> path
hali find --limit 100000 | fzf --delimiter '\t' --with-nth 2 | cut -f3

# Pick a Resource, then show its metadata
id=$(hali find --limit 100000 | fzf --delimiter '\t' --with-nth 2,3 | cut -f1) && hali show "$id"

# Search titles as you type. hali matches the text as a case-insensitive substring
fzf --disabled \
    --bind 'start:reload:hali find --limit 1000 --path-only --title={q} || true' \
    --bind 'change:reload:hali find --limit 1000 --path-only --title={q} || true'
```

**Paths with a space work. Paths with a tab or a newline do not.** `find`'s text output and
`--path-only` print them escaped, as `tab\u{9}name.md` and `new\u{a}line.md`, and no file has that
name. Titles taken from such names show `�` in their place. The functions below read `--json`
instead, which keeps the real path.

## Shell functions

Put these in `~/.bashrc`. Each takes extra `hali find` filters, such as `--type How-to`,
`--stale` or `--tag postgres`. In the picker, Shift-Tab marks an entry and moves up; Enter takes every marked one.

```bash
# Pick Resources. Prints NUL-separated records: id <tab> title <tab> path
_hali_pick() {
    hali find --limit 100000 --json --fields id,title,path "$@" |
        jq -j '.results[] | "\(.id)\t\(.title)\t\(.path)\u0000"' |
        fzf --read0 --print0 --multi --delimiter '\t' --with-nth 2,3
}

# Open the picked files in your editor
hopen() {
    local path
    local -a paths=()
    while IFS=$'\t' read -r -d '' _ _ path; do paths+=("$path"); done < <(_hali_pick "$@")
    ((${#paths[@]})) && "${EDITOR:-nvim}" "${paths[@]}"
}

# Run a hali command once per picked Resource, with its id added at the end
_hali_each() {
    local -a cmd=() filters=() ids=()
    local id
    while (($#)) && [[ $1 != -- ]]; do cmd+=("$1"); shift; done
    shift
    filters=("$@")
    while IFS=$'\t' read -r -d '' id _; do ids+=("$id"); done < <(_hali_pick "${filters[@]}")
    # A plain loop, not xargs: hali can still ask you to confirm
    for id in "${ids[@]}"; do hali "${cmd[@]}" "$id"; done
}

hshow() { _hali_each show -- "$@"; }
htag() { local c=$1; shift; _hali_each edit --add-tag "$c" -- "$@"; }
huntag() { local c=$1; shift; _hali_each edit --remove-tag "$c" -- "$@"; }
hrefresh() { _hali_each refresh -- "$@"; }
hforget() { _hali_each forget -- "$@"; }

# Pick a Concept by label or synonym, then open what is tagged with it or with a narrower one
htopic() {
    local id
    id=$(hali concept list --limit 100000 --json |
        jq -r '.results[] | [.id, .label, (.alt_labels | join(", "))] | @tsv' |
        fzf --delimiter '\t' --with-nth 2.. | cut -f1)
    [[ -n $id ]] && hopen --tag="$id"
}

# Pick one Resource, then open the ones related to it
hrelated() {
    local id
    id=$(hali find --limit 100000 | fzf --delimiter '\t' --with-nth 2,3 | cut -f1)
    [[ -n $id ]] && hopen --related-to "$id"
}
```

| Command | What you see |
|---|---|
| `hopen` | Titles and paths; the picked files open in your editor |
| `hopen --type How-to` | The same, only How-to documents |
| `htopic`, then type a synonym such as `DBMS` | The line `databases  DBMS`; then the Resources under `databases` |
| `hshow` | The `hali show` text of each picked Resource |
| `htag postgres` | `edited resource <id> "<title>"` per pick, or `unchanged resource …` |
| `hrefresh --stale` | `hali refresh`'s summary for each picked Stale Resource |
| `hforget --missing` | `forget resource <id> "<title>" <path>? [y/N]` for each pick |

Pressing Esc, or matching nothing, does nothing.

### Before you use `hforget`

`forget` removes a Resource from the catalog (the file is left alone), and asks first. Do not add
`--yes` to a loop or a pipe: it removes everything you marked without asking. For the same reason
do not pipe ids into `xargs hali forget`: there hali has no terminal to ask on, and fails with
`CONFIRMATION_REQUIRED`.

## Key binding

```bash
# Alt-o opens the picker (add after the functions in ~/.bashrc)
bind -x '"\eo": hopen'
```

## Compared with the Neovim plugin

The plugin's Telescope picker previews a metadata card and browses the Concept and Type trees from
inside the editor. These recipes work from any shell and can change metadata, which the plugin
never does.
