# How to back up and restore your hali data

hali has no backup command. The catalog is a directory of plain Turtle files, so a backup is a
copy of that directory. This guide copies it somewhere safe, checks the copy, and brings it back.

## Before you start

- **Where the store is.** `~/.local/share/hali/`, unless `HALI_DATA_DIR` is set. `hali describe`
  prints the path on its `store` line. It holds `vocabulary.ttl`, `resources.ttl` and, only if you
  wrote one, `extensions.ttl` ([spec §3.1 and §4](../spec.md)). `.lock` is an empty file that hali
  recreates on the next write, so a backup can skip it.
- **The store does not hold your files.** hali catalogs them where they are, and records their
  paths, hashes, titles, Types and tags. Back the files up separately, or a restore brings back
  records of files that are not there.
- **Back up while no `hali` command is running.** Each file is replaced atomically, so a copied
  file is always whole. A copy taken during a write could still pair a `vocabulary.ttl` and a
  `resources.ttl` from different moments ([spec §3.3](../spec.md)).

## Back up

```bash
# Where the store is: HALI_DATA_DIR if set, else the default
STORE="${HALI_DATA_DIR:-$HOME/.local/share/hali}"

# One dated archive of the store. tar keeps the file modes hali needs (dir 0700, files 0600);
# --exclude=.lock skips the lock file, which hali recreates.
tar -czf ~/hali-backup-$(date +%F).tar.gz -C "$(dirname "$STORE")" --exclude=.lock "$(basename "$STORE")"

# Optional: your config, if you have one
cp -a ~/.config/hali/config.toml ~/hali-config.toml.bak
```

## Check a backup before you need it

Restore into a scratch directory and ask hali about it. Nothing here touches your real store.

```bash
# Unpack the archive somewhere harmless (use your archive's name)
mkdir -p /tmp/hali-restore-test
tar -xzf ~/hali-backup-2026-12-10.tar.gz -C /tmp/hali-restore-test

# HALI_DATA_DIR points hali at the copy. validate writes nothing; it checks the SHACL shapes.
HALI_DATA_DIR=/tmp/hali-restore-test/hali hali validate
HALI_DATA_DIR=/tmp/hali-restore-test/hali hali describe    # the counts should match what you expect
```

The archive's top directory has the name of the store directory (`hali` for the default), so the
scratch path ends in `hali`. If you set `HALI_DATA_DIR` to a directory with another name, use that
name instead.

## Restore

```bash
STORE="${HALI_DATA_DIR:-$HOME/.local/share/hali}"

# Keep the current store aside: extracting over it would overwrite it
if [ -e "$STORE" ]; then mv "$STORE" "$STORE.old"; fi

# Unpack next to where the store belongs (use your archive's name)
tar -xzf ~/hali-backup-2026-12-10.tar.gz -C "$(dirname "$STORE")"

# Only if the modes were lost on the way (a zip, a copy from another disk, a restore as root):
# hali refuses a data dir that group or others can write, and says
#   error: the data dir ... is writable by group or others; hali will not use it
chmod 700 "$STORE"
chmod 600 "$STORE"/*.ttl

# Check the result
hali validate && hali describe
```

## If your files moved

Paths are stored as absolute paths. After a restore on another machine, or under a different home
directory, the files are not where hali recorded them, and those Resources are
[Missing](../../GLOSSARY.md). Files that changed since they were cataloged are Stale.

```bash
# List the Resources whose file is gone
hali find --missing --path-only

# Preview, then run: search a directory for the moved files and re-point their Resources.
# Without --root, relink searches the default root (files.dir).
hali --dry-run relink --root ~/new/location
hali relink --root ~/new/location

# Re-record the hash, size and modification time of files that changed
hali find --stale --path-only
hali --dry-run refresh --all
hali refresh --all
```

## Alternative: keep the store in git

Because hali writes sorted, deterministic Turtle, a change shows up as a small diff and the
directory can be put under git as it is ([spec §3.1](../spec.md)).

```bash
# One time: turn the store into a repository and ignore what hali recreates
STORE="${HALI_DATA_DIR:-$HOME/.local/share/hali}"
cd "$STORE"
git init
printf '.lock\n.*.tmp\n' > .gitignore
git add -A && git commit -m "hali store"

# Later, after a session of changes: see them, then save them
git diff --stat
git commit -am "hali store"

# Undo changes since the last commit (restores the files; the working copy is replaced)
git checkout -- .

# Restore on another machine: clone it where the store belongs
git clone <your-repo-url> ~/.local/share/hali
hali validate && hali describe
```

A clone works as it is. If your umask makes the cloned directory group-writable, run
`chmod go-w ~/.local/share/hali`.
