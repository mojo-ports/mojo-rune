#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,struct,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/feat.rs').read_text().splitlines()
start=next(i for i,line in enumerate(src) if line.startswith('pub(crate) fn resolve_chain_flags'))
depth=0;seen=False
for i in range(start,len(src)):
    depth+=src[i].count('{')-src[i].count('}')
    seen|='{' in src[i]
    if seen and depth==0: end=i+1; break
pathlib.Path(sys.argv[1],'resolve_chain_flags.rs').write_text('\n'.join(src[start:end])+'\n')
def rec(ft,sel,on,off): return struct.pack('>HHII',ft,sel,on,off)
cases=[
 (0xf,[],[]),
 (0xf,[rec(1,2,4,0xb)],[ (1,2,False)]),
 (0xff,[rec(3,1,0x20,0xdf),rec(3,2,0x40,0xbf)],[(3,2,True)]),
 (0xf,[rec(1,1,3,0xc),rec(0,1,0,0),rec(1,2,8,7)],[(1,2,False)]),
 (0xffff,[rec(5,9,0x100,0xff00),rec(5,8,0x200,0xfe00)],[(5,9,True),(5,8,False)]),
 (0x1234,[rec(2,7,0x55,0xff0f)]+[b'\x99']*2,[(2,7,False)]),
]
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for default,entries,selectors in cases:
        raw=b''.join(entries)
        sel=';'.join(f'{a},{b},{int(c)}' for a,b,c in selectors)
        f.write(f'{default:08x}|'+','.join(map(str,raw))+'|'+sel+'\n')
PY
CHAIN_FLAGS_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_chain_flags/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_chain_flags/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT chain flag cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
