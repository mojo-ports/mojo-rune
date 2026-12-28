#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/kerx.rs').read_text().splitlines()
s=next(i for i,line in enumerate(src) if line.startswith('fn flip_glyphs'))
depth=0;seen=False
for i in range(s,len(src)):
    depth+=src[i].count('{')-src[i].count('}')
    seen|='{' in src[i]
    if seen and depth==0:e=i+1;break
pathlib.Path(sys.argv[1],'flip_glyphs.rs').write_text('\n'.join(src[s:e])+'\n')
for ids,chains in [([],[]),([7],[0]),([1,2,3],[4,-5,6]),([65534,0,8,9],[-7,0,11,-12])]:
    print(','.join(map(str,ids))+'|'+','.join(map(str,chains)))
PY
KERX_FLIP_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_flip_glyphs/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_flip_glyphs/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx glyph reversal cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
