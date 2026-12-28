#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/eligible.txt" <<'PY'
for coverage in (0,0x80000000,0x20000000,0xa0000000):
    for sub in (0,1,2,0xffffffff):
        for active in (0,1,2,3,0xffffffff):
            for ranged in (0,1):
                print(f'{coverage:08x}|{sub:08x}|{active:08x}|{ranged}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_subtable_eligible/Cargo.toml < "$work_dir/eligible.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_subtable_eligible/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/eligible.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT morx eligibility cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
