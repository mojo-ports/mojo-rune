#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/morx.rs').read_text().splitlines()
start=next(i for i,line in enumerate(src) if line.startswith('fn insert_glyphs'))
depth=0;seen=False;end=None
for i in range(start,len(src)):
    depth += src[i].count('{')-src[i].count('}')
    seen |= '{' in src[i]
    if seen and depth==0: end=i+1; break
pathlib.Path(sys.argv[1],'insert_glyphs.rs').write_text('\n'.join(src[start:end])+'\n')
cases=[
([1,2],1,[0,10,0,11],0,2,8),
([1,2],0,[255,255],0,1,3),
([1,2],2,[0,5],0,1,3),
([1,2],1,[0,5,0,6,0,7],1,2,8),
([1,2],1,[0,5],1,1,8),
([1,2],1,[0,5],0,0,8),
([1,2],1,[255,255],0,1,8),
([1,2],1,[0,5],0,1,2),
([1,2],1,[0,5],0,1,8),
([1,2],1,[0,5],99,1,8),
]
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for ids,at,actions,ai,count,limit in cases:
        f.write(','.join(map(str,ids))+f'|{at}|'+','.join(map(str,actions))+f'|{ai}|{count}|{limit}\n')
PY
INSERT_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_insert_glyphs/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_insert_glyphs/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT insertion cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
