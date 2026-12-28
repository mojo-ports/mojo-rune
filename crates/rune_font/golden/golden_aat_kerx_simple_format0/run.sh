#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/kerx.rs').read_text().splitlines()
def extract(name,path):
    s=next(i for i,line in enumerate(src) if line.startswith(name))
    depth=0;seen=False
    for i in range(s,len(src)):
        depth+=src[i].count('{')-src[i].count('}')
        seen|='{' in src[i]
        if seen and depth==0:e=i+1;break
    pathlib.Path(sys.argv[1],path).write_text('\n'.join(src[s:e])+'\n')
extract('fn lookup_format_0','lookup_format_0.rs')
extract('fn apply_simple','apply_simple.rs')
body=struct.pack('>IIII',4,0,0,0)+b''.join(struct.pack('>Ih',a*65536+b,v) for a,b,v in ((1,2,-3),(2,3,5),(3,4,0),(7,8,6)))
cases=[
    (0,[10,11,12],[1,2,3],[100,200,300],[4,5,6]),
    (1,[10,11,12],[1,2,3],[100,200,300],[4,5,6]),
    (0,[10,11,12],[1,2,3],[100,200,300],[4,5,6],(1,2,3)),
    (1,[10,11,12],[1,2,3],[100,200,300],[4,5,6],(1,2,3)),
    (0,[10,11,12],[1,2,3],[100,200,300],[4,5,6],(1,3)),
    (0,[1,2],[1,2],[8,9],[0,0]),
]
for item in cases:
    cross,ids,clusters,adv,y,*allowed=item
    enabled=allowed[0] if allowed else (1,2,3,4,5,6,7,8,9,10,11,12)
    print(body.hex()+f'|{cross}|'+','.join(map(str,enabled))+'|'+','.join(map(str,ids))+'|'+','.join(map(str,clusters))+'|'+','.join(map(str,adv))+'|'+','.join(map(str,y)))
PY
KERX_SIMPLE_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_simple_format0/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_simple_format0/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx simple format-0 cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
