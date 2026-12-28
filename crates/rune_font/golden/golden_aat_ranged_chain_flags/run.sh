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
def rec(ft,sel,on,off):return struct.pack('>HHII',ft,sel,on,off)
entries=b''.join([rec(1,1,1,0xfffffffe),rec(1,2,2,0xfffffffd),rec(2,1,4,0xfffffffb)])
selectors=['0,5,1,1,0','2,7,1,2,0','5,9,2,1,1']
cases=[
 (0xf,0,[]),(0xf,0,[selectors[0]]),(0xf,2,[selectors[0]]),(0xf,5,[selectors[0]]),
 (0xf,4,[selectors[0],selectors[1]]),(0xff,6,[selectors[0],selectors[2]]),
 (0xffff,7,[selectors[1],selectors[0]]),(0x1234,99,[selectors[2]]),
]
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for default,cluster,features in cases:
        f.write(f'{default:08x}|'+','.join(map(str,entries))+f'|{cluster}|'+';'.join(features)+'\n')
PY
RANGED_FLAGS_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_ranged_chain_flags/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_ranged_chain_flags/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s ranged AAT chain cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
