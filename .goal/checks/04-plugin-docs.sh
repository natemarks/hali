#!/usr/bin/env bash
# Goal map 3: spec 10 (the schema_version bullet) and doc/hali.txt 7 say why the plugin's
# exact-version check still works.
# shellcheck disable=SC2016 # backticks in the phrases are literal
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

flat() {
    tr '\n' ' ' | sed 's/\*\*//g' | tr -s ' '
}
bullet="$(awk '/^## /{s = /^## 10\./; f=0} /^- /{f = s && /^- \*\*`schema_version`:\*\*/} /^#/{f=0} f' docs/spec.md | flat)"
help="$(awk '/^7\. Health/{f=1} /^8\. Keymaps/{f=0} f' doc/hali.txt | flat)"

failed=0
need() {
    grep -Fq -- "$3" <<< "$2" || {
        echo "MISSING in $1: $3"
        failed=1
    }
}
spec='docs/spec.md 10, the schema_version bullet'
need "$spec" "$bullet" 'Adding a key keeps `schema_version` (§9.3) and the plugin ignores unknown keys'
need "$spec" "$bullet" 'a higher `schema_version` means a breaking change'
need 'doc/hali.txt 7' "$help" 'Adding a key keeps `schema_version` and the plugin ignores unknown keys'
need 'doc/hali.txt 7' "$help" 'a higher `schema_version` means a breaking change'
exit "$failed"
