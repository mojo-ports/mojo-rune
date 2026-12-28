#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/cases.txt" <<'PY'
cases=[([0]*8,0,2,0x8000,0),([0,1,2,3,4,5,6,7],8,8,0x8000,0),([10,11,12,13,14,15,16,17],8,99,0xA000,0),([5,6,7,8,9,10,11,12],4,0,0x2000,0),([5,6,7,8,9,10,11,12],4,3,0x8000,1),([20,21,22,23,24,25,26,27],5,30,0,0),([1,2,3,4,5,6,7,8],7,9,0x8000,0),([8,7,6,5,4,3,2,1],8,0,0x4000,0)]
for stack,depth,index,flags,eot in cases:print(','.join(map(str,stack))+f'|{depth}|{index}|{flags}|{eot}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_f1_stack/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_f1_stack/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s kerx format-1 stack cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
