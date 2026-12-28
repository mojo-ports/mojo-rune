#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/kerx.rs').read_text().splitlines()
s=next(i for i,line in enumerate(src) if line.startswith('fn lookup_format_0'))
depth=0;seen=False
for i in range(s,len(src)):
    depth+=src[i].count('{')-src[i].count('}')
    seen|='{' in src[i]
    if seen and depth==0:e=i+1;break
pathlib.Path(sys.argv[1],'lookup_format_0.rs').write_text('\n'.join(src[s:e])+'\n')
def body(pairs):
    return struct.pack('>IIII',len(pairs),0,0,0)+b''.join(struct.pack('>Ih',((l<<16)|r),v) for l,r,v in pairs)
pairs=[(1,2,-20),(1,9,0),(2,3,55),(0xffff,0xffff,-32768)]
cases=[(body(pairs),1,2),(body(pairs),1,9),(body(pairs),2,3),(body(pairs),0xffff,0xffff),(body(pairs),1,3),(body([]),0,0),(body(pairs)[:20],1,2),(body(pairs)[:34],2,3)]
for data,l,r in cases:print(data.hex()+f'|{l}|{r}')
PY
KERX0_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_format0/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_format0/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx format-0 pair cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
