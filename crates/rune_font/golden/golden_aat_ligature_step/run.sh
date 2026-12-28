#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/steps.txt" <<'PY'
lig=[0,10,0,11,0,12,0,13,0,14,0,15,0,16,0,17]
cases=[
([0,0,0,0],0,2,[0,0,0,3,0,4],lig,1),
([0x80,0,0,0],0,2,[0,0,0,3,0,4],lig,1),
([0x40,0,0,0],0,2,[0,0,0,3,0,4],lig,1),
([0xc0,0,0,0],0,2,[0,0,0,3,0,4],lig,1),
([0x3f,0xff,0xff,0xff],0,2,[0,0,0,3,0,4],lig,0),
([0,0,0,0],1,2,[0,0,0,3],lig,0),
([0,0,0,0],0,2,[0,0,0,3,0,4],lig,0xffffffff),
([0,0,0,0],0,2,[0,0],lig,0),
]
for a,i,g,c,l,cur in cases:
    print(','.join(f'{x:02x}' for x in a)+f'|{i}|{g}|'+','.join(map(str,c))+'|'+','.join(map(str,l))+f'|{cur}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_ligature_step/Cargo.toml < "$work_dir/steps.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_ligature_step/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/steps.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT ligature step cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
