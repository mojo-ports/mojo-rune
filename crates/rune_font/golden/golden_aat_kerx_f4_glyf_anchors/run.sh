#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/kerx.rs').read_text().splitlines()
s=next(i for i,line in enumerate(src) if line.startswith('fn resolve_f4_anchors'))
depth=0;seen=False
for i in range(s,len(src)):
    depth+=src[i].count('{')-src[i].count('}')
    seen|='{' in src[i]
    if seen and depth==0:e=i+1;break
pathlib.Path(sys.argv[1],'resolve_f4_anchors.rs').write_text('\n'.join(src[s:e])+'\n')
actions=struct.pack('>HHHH',1,1,0,1)
cases=[(actions,0,3,4,'10,20;30,40','-5,6;7,8'),(actions,1,3,4,'10,20;30,40','-5,6;7,8'),(actions,0,3,4,'10,20','-5,6;7,8'),(actions,0,3,4,'10,20;30,40','-5,6'),(actions,2,3,4,'10,20;30,40','-5,6;7,8'),(actions[:3],0,3,4,'10,20;30,40','-5,6;7,8'),(b'',0,3,4,'10,20','-5,6'),(actions,0,3,4,'','')]
for act,idx,mg,cg,mp,cp in cases:print(act.hex()+f'|{idx}|{mg}|{cg}|{mp}|{cp}')
PY
KERX_F4_GLYF_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_f4_glyf_anchors/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_f4_glyf_anchors/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx format-4 glyf-anchor cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
