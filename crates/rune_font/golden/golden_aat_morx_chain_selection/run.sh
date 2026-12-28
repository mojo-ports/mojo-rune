#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,struct,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/feat.rs').read_text().splitlines()
s=next(i for i,line in enumerate(src) if line.startswith('pub(crate) fn resolve_chain_flags'))
depth=0;seen=False
for i in range(s,len(src)):
    depth+=src[i].count('{')-src[i].count('}')
    seen|='{' in src[i]
    if seen and depth==0:e=i+1;break
pathlib.Path(sys.argv[1],'resolve_chain_flags.rs').write_text('\n'.join(src[s:e])+'\n')
def u16(x):return struct.pack('>H',x)
def u32(x):return struct.pack('>I',x&0xffffffff)
def record(ft,sel,on,off):return u16(ft)+u16(sel)+u32(on)+u32(off)
def feat(flags):
    recs=b''.join(struct.pack('>HHIHH',ft,0,0,fl,0) for ft,fl in sorted(flags.items()))
    return struct.pack('>IHHI',0x10000,len(flags),0,0)+recs
def chain(default=1,records=(),subs=((0,1),),declared=None,fc=None,broken_sub=False):
    featraw=b''.join(records)
    subraw=b''
    for coverage,flags in subs:
        subraw+=u32(8 if broken_sub else 12)+u32(coverage)+u32(flags)
    length=16+len(featraw)+len(subraw) if declared is None else declared
    return u32(default)+u32(length)+u32(len(records) if fc is None else fc)+u32(len(subs))+featraw+subraw
cases=[
 ('-','liga=1',chain(1,[record(1,2,2,0xfffffffd)],[(0,2)]),0,0),
 ('-','-',chain(1,[],[(0,2)]),0,0),
 ('-','liga=0',chain(1,[record(1,3,4,0xfffffffb)],[(0,4)]),0,0),
 (feat({1:0x8000,6:0}),'liga=1,tnum=1',chain(0x101,[record(1,2,2,0xfffffffd),record(6,0,0x100,0xfffffeff)],[(0,2),(0x40000000,0x100)]),0,0),
 (feat({1:0}),'liga=1',chain(1,[record(1,2,2,0xfffffffd)],[(0,2)]),0,0),
 ('-','zzzz=1',chain(3,[],[(0,1),(0x80000000,2),(0xa0000000,4)]),0,0),
 ('-','-',chain(1,[],[(0,2),(0x40000000,1)]),1,0),
 ('-','-',chain(1,[],[(0x80000000,1),(0xa0000000,1)]),0,0),
 ('-','-',chain(1,[],[(0,1)]),0,1),
 ('-','liga=1',chain(1,[record(1,2,2,0xfffffffd)],[(0,2)],declared=16),0,0),
 ('-','-',chain(1,[],[(0,1)],broken_sub=True),0,0),
 ('-','liga=1',chain(1,[record(1,2,2,0xfffffffd)],[(0,2),(0x10000000,2)]),0,0),
]
pathlib.Path(sys.argv[1],'cases.txt').write_text(''.join((('-' if f=='-' else f.hex())+'|'+settings+'|'+ch.hex()+f'|{ranged}|{rtl}\n') for f,settings,ch,ranged,rtl in cases))
PY
MORX_CHAIN_SELECTION_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_chain_selection/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_chain_selection/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s whole-chain morx selection cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
