#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/cases.txt" <<'PY'
cases=[(8,0,0,0,10,20,30),(-8,0,0,0,10,20,30),(8,1,0,9,10,20,30),(8,1,1,-3,10,20,30),(-8,1,2,4,10,20,30),(-32768,1,0,0,10,20,30),(-32768,1,2,-9,10,20,30),(-32768,0,2,-9,10,20,30)]
for case in cases:print('|'.join(map(str,case)))
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_f1_adjustment/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_f1_adjustment/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s kerx format-1 adjustment cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
