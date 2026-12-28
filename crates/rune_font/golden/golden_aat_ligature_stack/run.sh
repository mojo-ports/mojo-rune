#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/stacks.txt" <<'PY'
cases=[([],[]),([],[1]),([0],[1,2,3]),([1,2,3],[4,5]),(list(range(14)),[90,91,92,93]),(list(range(16)),[90,91]),(list(range(15)),[20,21,22]),(list(range(8)),list(range(8,20)))]
for stack,stored in cases:print(','.join(map(str,stack))+'|'+','.join(map(str,stored)))
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_ligature_stack/Cargo.toml < "$work_dir/stacks.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_ligature_stack/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/stacks.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT ligature stack cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
