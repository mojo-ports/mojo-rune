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
def rec(ft,sel,en,dis):return u16(ft)+u16(sel)+u32(en)+u32(dis)
def feat(flags):
    entries=b''.join(struct.pack('>HHIHH',ft,0,0,fl,0) for ft,fl in sorted(flags.items()))
    return struct.pack('>IHHI',0x10000,len(flags),0,0)+entries
def chain(default=1,records=(),subs=((0,1),),declared=None):
    fr=b''.join(records);sr=b''.join(u32(12)+u32(c)+u32(f) for c,f in subs)
    length=16+len(fr)+len(sr) if declared is None else declared
    return u32(default)+u32(length)+u32(len(records))+u32(len(subs))+fr+sr
cases=[
 ('-','liga=1@2:8',chain(1,[rec(1,2,2,0xfffffffd)],[(0,2)]),5,0),
 ('-','liga=1@2:8',chain(1,[rec(1,2,2,0xfffffffd)],[(0,2)]),9,0),
 ('-','liga=1@0:max',chain(1,[rec(1,2,2,0xfffffffd)],[(0,2)]),12,0),
 ('-','liga=1@0:max;liga=0@5:7',chain(1,[rec(1,2,2,0xfffffffd),rec(1,3,0,0xfffffffd)],[(0,2)]),5,0),
 (feat({6:0}),'tnum=1@3:8',chain(0xff,[rec(6,0,4,0xfffffffb),rec(6,1,2,0xfffffffd)],[(0,4)]),4,0),
 (feat({6:0x8000}),'tnum=1@3:8',chain(0xff,[rec(6,0,4,0xfffffffb),rec(6,1,2,0xfffffffd)],[(0,4)]),4,0),
 ('-','zzzz=1@0:max',chain(3,[],[(0,1)]),0,0),
 ('-','liga=1@0:max',chain(1,[rec(1,2,2,0xfffffffd)],[(0x80000000,2),(0xa0000000,2)]),2,0),
 ('-','liga=1@0:max',chain(1,[rec(1,2,2,0xfffffffd)],[(0,2)]),2,1),
 ('-','liga=1@0:max',chain(1,[rec(1,2,2,0xfffffffd)],[(0,2)],declared=16),2,0),
 ('-','liga=1@0:max',chain(1,[rec(1,2,2,0xfffffffd)],[(0,2),(0x40000000,1)]),2,0),
 ('-','liga=1@0:max',chain(1,[rec(1,2,2,0xfffffffd)],[(0,2),(0x10000000,4)]),2,0),
]
pathlib.Path(sys.argv[1],'cases.txt').write_text(''.join((('-' if f=='-' else f.hex())+'|'+settings+'|'+ch.hex()+f'|{cluster}|{rtl}\n') for f,settings,ch,cluster,rtl in cases))
PY
MORX_RANGED_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_ranged_selection/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_ranged_selection/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s per-cluster morx feature-selection cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
