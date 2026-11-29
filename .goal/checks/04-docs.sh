#!/usr/bin/env bash
# Goal map 8 and 9: the README, docs/spec.md (10.1, 10.4, 12, 13.2, 14.7), .gitignore, `make help`
# and the AGENTS.md command table say what this change built. Each missing fact is printed.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

# has <file> <plain text> <what>: the file holds the text.
has() {
    grep -Fq -- "$2" "$1" || missing "$1: $3 (no \"$2\")"
}

# section <file> <start-regex> <stop-regex>: the lines from the first start match up to, not
# including, the next stop match.
section() {
    awk -v start="$2" -v stop="$3" '
        $0 ~ start && !on { on = 1; print; next }
        on && $0 ~ stop { exit }
        on { print }
    ' "$1"
}

# in <text> <plain text> <what>
in_text() {
    grep -Fq -- "$2" <<< "$1" || missing "$3 (no \"$2\")"
}

# ---- README (goal map 8) ----------------------------------------------------------------------

readme=README.md
has "$readme" '{ "natemarks/hali", version = "*" }' "the lazy.nvim install line, verbatim"
has "$readme" 'vim.pack.add({ { src = "https://github.com/natemarks/hali", version = vim.version.range("0.x") } })' "the vim.pack install line, verbatim"
for pair in \
    "<leader>of|[O]ntology [F]ind" \
    "<leader>oc|[O]ntology [C]oncepts" \
    "<leader>ot|[O]ntology [T]ypes" \
    "<leader>or|[O]ntology [R]elated" \
    "<leader>oi|[O]ntology [I]nfo"; do
    has "$readme" "${pair%%|*}" "the keymap suggestion ${pair%%|*}"
    has "$readme" "${pair#*|}" "the which-key desc of ${pair%%|*}"
done
has "$readme" "[O]ntology" "the [O]ntology which-key group"
has "$readme" "<leader>o" "the <leader>o group"
has "$readme" ":checkhealth hali" "the health command"
has "$readme" "vim.ui.select" "the fallback without Telescope"
has "$readme" "Neovim 0.12" "the Neovim version"
has "$readme" ":help hali" "the help file"
grep -Eiq 'no (default )?keymaps|sets no keymaps|no keymaps by default' "$readme" ||
    missing "$readme: it does not say the plugin sets no default keymaps"

# ---- docs/spec.md (goal map 9) ----------------------------------------------------------------

spec=docs/spec.md
if grep -Fq "Until that fallback is built" "$spec"; then
    missing "$spec: the sentence \"Until that fallback is built\" is still there"
fi
if grep -Fq "the pickers need telescope.nvim" "$spec"; then
    missing "$spec: it still names the ERROR \"the pickers need telescope.nvim\""
fi

s101="$(section "$spec" '^### 10\.1 ' '^### ')"
in_text "$s101" "vim.ui.select" "$spec 10.1: the fallback lines and their escaping"

s104="$(section "$spec" '^### 10\.4 ' '^(---|## |### )')"
[ -n "$s104" ] || missing "$spec: no section 10.4"
for fact in \
    "vim.ui.select" \
    "hali.resource" \
    "hali.action" \
    "hali.concept" \
    "hali.type" \
    "open in a vertical split" \
    "yank the path" \
    ":checkhealth hali" \
    "schema_version" \
    "upgrade the plugin" \
    "upgrade the hali CLI" \
    "Neovim 0.12 or later" \
    "nvim-web-devicons" \
    "lua-install-test"; do
    in_text "$s104" "$fact" "$spec 10.4"
done

s12="$(section "$spec" '^## 12\. ' '^## ')"
grep -Eq 'health, select' <<< "$s12" || missing "$spec 12: the lua/hali list lacks \"health, select\""
if grep -Fq "planned (#32)" <<< "$s12"; then
    missing "$spec 12: \"planned (#32)\" is still there"
fi

s132="$(section "$spec" '^### 13\.2 ' '^### ')"
row="$(grep -F "| \`lua-install-test\`" <<< "$s132")"
[ -n "$row" ] || missing "$spec 13.2: no lua-install-test row"
for fact in "lazy.nvim" "vim.pack" "offline" "LAZY_REV"; do
    in_text "$row" "$fact" "$spec 13.2 lua-install-test row"
done
grep -Fq "Not in \`static\`" <<< "$row" || grep -Fq "not in \`static\`" <<< "$row" ||
    missing "$spec 13.2: the lua-install-test row does not say it is not in static"

s147="$(section "$spec" '^### 14\.7 ' '^(---|## |### )')"
in_text "$s147" "lua-install-test" "$spec 14.7"
in_text "$s147" "vim.pack" "$spec 14.7"
in_text "$s147" "offline" "$spec 14.7"

# ---- .gitignore, make help, AGENTS.md (goal map 9) --------------------------------------------

grep -Eq '^/?doc/tags$' .gitignore || missing ".gitignore: no doc/tags line"
make --no-print-directory help 2> /dev/null | grep -Eq '^lua-install-test:' ||
    missing "make help does not list lua-install-test"
grep -Fq "| \`make lua-install-test\`" AGENTS.md || missing "AGENTS.md: no command table row for make lua-install-test"
grep -Fq "\`make lua-install-test\`" AGENTS.md || missing "AGENTS.md: make lua-install-test is not named"

# ---- review findings: hali-security, and the release-tag wording ------------------------------

# doc/hali.txt `hali-security` must not claim that every CLI string is escaped: spec 10.1 says
# the Telescope Resource lines are not yet escaped, and open.run notifies raw paths.
security="$(section doc/hali.txt '\*hali-security\*' '^ vim:')"
flat="$(tr '\n' ' ' <<< "$security" | tr -s ' ')"
[ -n "$security" ] || missing "doc/hali.txt: no hali-security section"
if grep -Fq "Every string from the CLI is escaped" <<< "$flat"; then
    missing "doc/hali.txt hali-security still says \"Every string from the CLI is escaped\" (spec 10.1: Telescope Resource lines and path notifications are not yet escaped)"
fi
for needle in "not yet escaped" "Telescope" "notification"; do
    grep -Fq -- "$needle" <<< "$flat" ||
        missing "doc/hali.txt hali-security does not name the exception (no \"$needle\"): Telescope entry lines and path notifications are not yet escaped"
done

# The install lines follow release tags; they do not wait for one named release.
for file in README.md doc/hali.txt; do
    if grep -Fq "once \`v0.1.0\` is tagged" "$file"; then
        missing "$file says the install lines resolve \"once \`v0.1.0\` is tagged\": say a v0.x release tag"
    fi
    grep -Fq "\`v0.x\`" "$file" || missing "$file: no \`v0.x\` release tag wording"
    tr '\n' ' ' < "$file" | tr -s ' ' | grep -Fq 'release tag' || missing "$file: does not say \"release tag\""
done

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: the docs describe the health check, the fallback, the install test and the help file"
