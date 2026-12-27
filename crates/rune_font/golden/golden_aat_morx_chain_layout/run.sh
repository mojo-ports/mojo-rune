#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/layout.txt" <<'PY'
for chain,features in ((16,0),(28,1),(40,2),(64,4),(15,0),(27,1),(39,2),(100,7),(0,0),(0xffffffff,0xffffffff)):
    print(f'{chain}|{features}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_chain_layout/Cargo.toml < "$work_dir/layout.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_chain_layout/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/layout.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT morx chain layout cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
