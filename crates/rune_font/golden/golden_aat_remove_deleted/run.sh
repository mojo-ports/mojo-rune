#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/glyphs.txt" <<'PY'
cases=[[1],[65535],[1,65535,2],[65535,65535,3],[1,2,3],[1,65535,2,65535,3,65535],list(range(100))]
for case in cases:print(','.join(map(str,case)))
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_remove_deleted/Cargo.toml < "$work_dir/glyphs.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_remove_deleted/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/glyphs.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT deleted-glyph cleanup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
