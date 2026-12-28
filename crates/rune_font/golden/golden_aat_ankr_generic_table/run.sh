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
    return '\n'.join(kerx[s:e])+'\n'
parse=extract('pub fn parse','parse.rs')
anchor=extract('pub fn anchor','anchor.rs')
pathlib.Path(sys.argv[1],'ankr_impl.rs').write_text("impl<'a> Ankr<'a> {\n"+parse+anchor+"}\n")
glyphs=struct.pack('>IhhhhIhhhhIhh',2,10,-20,30,40,2,-7,9,110,120,1,200,-300)
def fmt0(vals):return struct.pack('>H',0)+b''.join(struct.pack('>H',x) for x in vals)
def fmt2(vals):return struct.pack('>HHHHHH',2,6,len(vals),0,0,0)+b''.join(struct.pack('>HHH',i,i,v) for i,v in enumerate(vals))
def fmt4(vals):return struct.pack('>HHHHHH',4,6,1,6,0,0)+struct.pack('>HHH',len(vals)-1,0,18)+b''.join(struct.pack('>H',x) for x in vals)
def fmt6(vals):return struct.pack('>HHHHHH',6,4,len(vals),0,0,0)+b''.join(struct.pack('>HH',i,x) for i,x in enumerate(vals))
def fmt8(vals):return struct.pack('>HHH',8,0,len(vals))+b''.join(struct.pack('>H',x) for x in vals)
def fmt10(vals):return struct.pack('>HHHH',10,2,0,len(vals))+b''.join(struct.pack('>H',x) for x in vals)
lookups=[fmt0([0,12,24,36]),fmt2([0,12,24,36]),fmt4([0,12,24,36]),fmt6([0,12,24,36]),fmt8([0,12,24,36]),fmt10([0,12,24,36])]
for lookup in lookups:
    table=struct.pack('>HHII',0,0,12,12+len(lookup))+lookup+glyphs
    for gid,point in ((0,0),(1,1),(2,0),(3,0),(4,0),(1,2)):print(table.hex()+f'|{gid}|{point}')
good=struct.pack('>HHII',0,0,12,20)+fmt0([0,12])+glyphs
for bad in (good[:4],struct.pack('>HHII',1,0,12,20)+fmt0([0,12])+glyphs,struct.pack('>HHII',0,0,999,20)+fmt0([0,12])+glyphs,struct.pack('>HHII',0,0,12,999)+fmt0([0,12])+glyphs):print(bad.hex()+'|0|0')
PY
ANKR_TABLE_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_ankr_generic_table/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_ankr_generic_table/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s full-table AAT ankr-anchor cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
