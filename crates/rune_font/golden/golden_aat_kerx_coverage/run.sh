#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/cases.txt" <<'PY'
for flags in range(16):
    cov=(0x80000000 if flags&1 else 0)|(0x40000000 if flags&2 else 0)|(0x10000000 if flags&4 else 0)|(0x0E000000 if flags&8 else 0)
    for fmt in range(256):
        for rtl in (0,1): print(f'{cov|fmt:08x}|{rtl}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_coverage/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_coverage/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx coverage cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
