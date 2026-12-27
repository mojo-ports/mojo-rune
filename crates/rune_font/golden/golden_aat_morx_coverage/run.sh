#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/coverage.txt" <<'PY'
for subtype in range(8):
    for vertical in (0,1):
        for descending in (0,1):
            for all_dirs in (0,1):
                for logical in (0,1):
                    c=(vertical<<31)|(descending<<30)|(all_dirs<<29)|(logical<<28)|subtype
                    for rtl in (0,1): print(f'{c:08x}|{rtl}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_coverage/Cargo.toml < "$work_dir/coverage.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_coverage/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/coverage.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT morx coverage cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
