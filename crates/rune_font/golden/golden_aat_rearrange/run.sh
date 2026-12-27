#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import itertools,pathlib,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/morx.rs').read_text().splitlines()
const_start=next(i for i,line in enumerate(src) if line.startswith('const REARRANGEMENT_VERBS'))
fn_start=next(i for i,line in enumerate(src) if line.startswith('fn rearrange_span'))
depth=0;seen=False;end=None
for i in range(fn_start,len(src)):
    depth += src[i].count('{')-src[i].count('}')
    seen |= '{' in src[i]
    if seen and depth==0: end=i+1; break
pathlib.Path(sys.argv[1],'rearrange.rs').write_text('\n'.join(src[const_start:const_start+18]+['']+src[fn_start:end])+'\n')
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    cases=[]
    for verb in range(16):
        for length in (1,2,3,4,6):
            ids=list(range(10,10+length))
            cases.append((verb,0,length,ids))
    cases += [(15,1,7,list(range(10,18))),(6,2,2,[1,2,3,4]),(4,0,65,list(range(65)))]
    for verb,start,end,ids in cases:
        f.write(f'{verb}|{start}|{end}|'+','.join(map(str,ids))+'\n')
PY
REARRANGE_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_rearrange/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_rearrange/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT rearrangement cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
