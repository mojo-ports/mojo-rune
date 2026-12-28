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
def u32(x):return struct.pack('>I',x)
def case(default,records,selectors,cov=0,sub=1,ranged=0,rtl=0,declared=None,short=False):
    raw=b''.join(u16(ft)+u16(setting)+u32(enable)+u32(disable) for ft,setting,enable,disable in records)
    length=16+len(raw) if declared is None else declared
    chain=(u32(default)+u32(length)+u32(len(records))+u32(0)+raw)
    if short:chain=chain[:12]
    sel=';'.join(f'{ft},{setting},{int(exclusive)}' for ft,setting,exclusive in selectors) or '-'
    return f'{chain.hex()}|{sel}|{cov:08x}|{sub:08x}|{ranged}|{rtl}'
cases=[
 case(0xf,[],[]),
 case(0xf,[(1,2,4,0xb)],[(1,2,False)]),
 case(0xf,[(1,2,4,0xb)],[(1,3,False)],sub=0x10),
 case(0xff,[(6,1,0x10,0xef),(6,2,0x20,0xdf)],[(6,2,True)]),
 case(0x3,[(1,2,4,0xb),(0,1,0,0),(1,2,8,7)],[(1,2,False)]),
 case(0x1,[],[],sub=0x800,ranged=1),
 case(0x1,[],[],cov=0x80000000),
 case(0x1,[],[],cov=0xa0000000),
 case(0x1,[],[],cov=0x40000000),
 case(0x1,[],[],rtl=1),
 case(0xf,[(1,2,4,0xb)],[(1,2,False)],sub=0x10),
 case(0xf,[(1,2,4,0xb)],[(1,2,False)],declared=16),
 case(0xf,[],[],short=True),
]
pathlib.Path(sys.argv[1],'cases.txt').write_text('\n'.join(cases)+'\n')
PY
MORX_FEATURE_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_feature_decision/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_feature_decision/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s morx feature-selection cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
