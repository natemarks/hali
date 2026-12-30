#!/usr/bin/env bash
# Seed a hali store with a starter vocabulary. Safe to run again: what exists is skipped.
# Uses your default store; set HALI_DATA_DIR to try it on another one.
set -euo pipefail

# Edit these lists to grow the starter vocabulary.
# The four Divio document types (https://docs.divio.com/documentation-system/)
types=(Tutorial How-to Reference Explanation)
# Topic Concepts
concepts=(Imprivata)

for type in "${types[@]}"; do
    if hali find --type "$type" --limit 1 >/dev/null 2>&1; then
        echo "exists: type $type"
    else
        hali type add "$type"
    fi
done

for concept in "${concepts[@]}"; do
    if hali concept show "$concept" >/dev/null 2>&1; then
        echo "exists: concept $concept"
    else
        hali concept add "$concept"
    fi
done
