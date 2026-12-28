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
s=next(i for i,line in enumerate(kerx) if line.startswith('fn lookup_format_2'))
depth=0;seen=False
for i in range(s,len(kerx)):
    depth+=kerx[i].count('{')-kerx[i].count('}')
    seen|='{' in kerx[i]
    if seen and depth==0:e=i+1;break
pathlib.Path(sys.argv[1],'lookup_format_2.rs').write_text('\n'.join(kerx[s:e])+'\n')
def make(left_off=28,right_off=38,array_off=48,truncate=False):
    header=struct.pack('>III',12+16+10+12,0,0)+struct.pack('>IIII',0,left_off,right_off,array_off)
    left=struct.pack('>HHHHH',0,0,1,2,3)
    right=struct.pack('>HHHHH',0,0,2,1,3)
    arr=struct.pack('>hhhhhh',-10,-20,-30,-40,-50,60)
    raw=header+left+right+arr
    return raw[:-1] if truncate else raw
cases=[(make(),1,2),(make(),2,1),(make(),99,99),(make(),0,1),(make(array_off=65535),1,2),(make(truncate=True),1,2),(make(left_off=65535),1,2)]
for data,l,r in cases:print(data.hex()+f'|{l}|{r}')
PY
KERX2_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_format2/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_format2/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx format-2 pair cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
