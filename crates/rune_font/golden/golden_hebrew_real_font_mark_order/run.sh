#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
golden="$repo_root/crates/rune_font/golden/golden_hebrew_real_font_mark_order"
font="${HEBREW_FONT:-/System/Library/Fonts/Supplemental/NewPeninimMT.ttc}"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$repo_root"
awk '
    /^const INSERTION_SORT_LIMIT:/ { copy = 1 }
    /^\/\/\/ Returns .*Hebrew .*GSUB/ { exit }
    copy { print }
' upstream/src/crates/rune-font/src/ot/complex/hebrew.rs > "$work_dir/hebrew_marks.rs"
HEBREW_MARK_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" \
    cargo run --offline --quiet --manifest-path "$golden/Cargo.toml" -- "$font" \
    > "$work_dir/rust.txt"
diff -u "$golden/expected.txt" "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none --Werror -I crates \
    "$golden/main.mojo" -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"
diff -u "$golden/expected.txt" "$work_dir/mojo.txt"
printf 'New Peninim Hebrew mark-order/cluster oracle matched for %s.\n' 'בְּ'
