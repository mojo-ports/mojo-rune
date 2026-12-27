#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/actions.txt" <<'PY'
cases=[
    ([0x00000000],0,2,[100,101,102,103]),
    ([0x80000000],0,2,[100,101,102,103]),
    ([0x40000000],0,2,[100,101,102,103]),
    ([0xC0000000],0,2,[100,101,102,103]),
    ([0x3FFFFFFF],0,2,[100,101,102,103]),
    ([0x20000001],0,2,[100,101,102,103]),
    ([0x3FFFFFFE],0,1,[100,101,102,103]),
    ([0x00000001],0,1,[100,101,102,103]),
    ([0x00000000],1,2,[100,101,102,103]),
    ([],0,0,[100]),
    ([0x00000000],0,0,[]),
    ([0x80000000,0x40000000],1,0,[7,8]),
]
for words,idx,gid,components in cases:
    print(','.join(f'{w:08x}' for w in words)+f'|{idx}|{gid}|'+','.join(map(str,components)))
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_ligature_action/Cargo.toml < "$work_dir/actions.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_ligature_action/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/actions.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT ligature action cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
