#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

sed -n '/^const fn is_halant_use(/,$p' \
    upstream/src/crates/rune-font/src/ot/complex/use_shaper/reorder.rs > "$work_dir/reorder.rs"
awk '
    /^pub\(crate\) fn merge_cluster_range\(/ { copy = 1 }
    copy { print }
    copy { opens = gsub(/\{/, "{"); closes = gsub(/\}/, "}"); depth += opens - closes; if (depth == 0) exit }
' upstream/src/crates/rune-font/src/ot/complex/mod.rs > "$work_dir/merge.rs"
USE_REORDER_SOURCE="$work_dir/reorder.rs" USE_MERGE_RANGE_SOURCE="$work_dir/merge.rs" \
    rustc --edition=2024 -A non_snake_case -A non_upper_case_globals -A dead_code -O \
    crates/rune_font/golden/golden_use_reorder/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --Werror --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_use_reorder/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s USE reorder cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
