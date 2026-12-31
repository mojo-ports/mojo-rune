#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../../../.." && pwd)
out=$(mktemp)
trap 'rm -f "$out"' EXIT HUP INT TERM
cache=${MODULAR_CACHE_DIR:-${TMPDIR:-/tmp}/rune-50-14-modular-cache}

MODULAR_CACHE_DIR="$cache" \
    pixi run mojo run --target-accelerator=none --Werror -I "$root/crates" \
    "$here/engine_incremental_splice_golden.mojo" > "$out"
diff -u "$here/expected.txt" "$out"
echo "engine_incremental_splice: $(wc -l < "$out") lines, diff 0"
