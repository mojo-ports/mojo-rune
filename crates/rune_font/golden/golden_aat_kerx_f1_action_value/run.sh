#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/cases.txt" <<'PY'
import struct
values=struct.pack('>hhhhhhhh',0,1,-1,-2,-32768,32767,-300,42)
cases=[(values,0,0),(values,1,1),(values,2,2),(values,3,3),(values,4,0),(values,5,1),(values,6,9),(values,7,0),(values[:7],3,1),(b'',0,0)]
for data,index,tuples in cases:print(data.hex()+f'|{index}|{tuples}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_f1_action_value/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_f1_action_value/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s kerx format-1 action-value cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
