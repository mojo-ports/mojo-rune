#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
state=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
s=next(i for i,line in enumerate(state) if line.startswith('pub(crate) fn lookup_u16'))
e=next(i for i,line in enumerate(state) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup.rs').write_text('\n'.join(state[s:e])+'\n')
kerx=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/kerx.rs').read_text().splitlines()
def extract(start,path):
    s=next(i for i,line in enumerate(kerx) if line.strip().startswith(start))
    depth=0;seen=False
    for i in range(s,len(kerx)):
        depth+=kerx[i].count('{')-kerx[i].count('}')
        seen|='{' in kerx[i]
        if seen and depth==0:e=i+1;break
    content='\n'.join(kerx[s:e])+'\n'
    if path=='ankr_anchor.rs':content="impl Ankr<'_> {\n"+content+"}\n"
    pathlib.Path(sys.argv[1],path).write_text(content)
extract('pub fn anchor(','ankr_anchor.rs')
extract('fn resolve_f4_anchors','resolve_f4_anchors.rs')
lookup=struct.pack('>HHHH',0,0,12,20)
glyphs=struct.pack('>IhhhhIhh',2,10,-20,30,40,1,-7,9)
ankr=struct.pack('>HHII',0,0,12,20)+lookup+glyphs
actions=struct.pack('>HHHH',1,0,0,1)
cases=[(ankr,actions,0,0,1),(ankr,actions,1,0,1),(ankr,actions,0,0,9),(ankr,actions,0,9,1),(ankr,actions,2,0,1),(ankr,actions[:3],0,0,1),(ankr[:7],actions,0,0,1),(ankr,actions,0,1,0)]
for table,act,idx,mark,curr in cases:print(table.hex()+'|'+act.hex()+f'|{idx}|{mark}|{curr}')
PY
KERX_F4_ANKR_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_f4_ankr_anchors/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_f4_ankr_anchors/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx format-4 ankr-anchor cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
