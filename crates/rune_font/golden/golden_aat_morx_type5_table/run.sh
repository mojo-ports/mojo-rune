#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
sed '/^fn main()/,$d' crates/rune_font/golden/golden_aat_morx_type5_apply/src/main.rs > "$work_dir/body.rs"
python3 - "$work_dir" <<'PY'
import pathlib,struct,sys
def u16(x):return struct.pack('>H',x&0xffff)
def u32(x):return struct.pack('>I',x&0xffffffff)
def body():
    b=bytearray(u32(3)+u32(20)+u32(30)+u32(42)+u32(66))
    b+=u16(8)+u16(1)+u16(2)+u16(2)+u16(2)
    b+=struct.pack('>HHHHHH',0,0,1,0,0,2)
    b+=u16(0)+u16(0)+u16(0xffff)+u16(0xffff)
    b+=u16(1)+u16(0x8000)+u16(0xffff)+u16(0xffff)
    b+=u16(1)+u16(0x21)+u16(1)+u16(0)
    b+=u16(8)+u16(9)
    return bytes(b)
def table(version=2,default=1,subflags=1,kind=5,features=0,coverage=0,subtypes=None,bad=False):
    b=bytearray(body())
    if bad:b=b[:19]
    types=[kind] if subtypes is None else subtypes
    subs=b''.join(u32(12+len(b))+u32(t|coverage)+u32(subflags)+b for t in types)
    chain=u32(default)+u32(16+features*12+len(subs))+u32(features)+u32(len(types))+bytes(features*12)+subs
    return struct.pack('>HHI',version,0,len([chain]))+chain
cases=[(table(),20,10,'1,2'),(table(version=3),20,10,'1,2'),(table(default=0),20,10,'1,2'),(table(subflags=2),20,10,'1,2'),(table(kind=4),20,10,'1,2'),(table(features=1),20,10,'1,2'),(table(coverage=0x80000000),20,10,'1,2'),(table(coverage=0x40000000),20,10,'1,2'),(table(subtypes=[5,5]),20,10,'1,2'),(table(bad=True),20,10,'1,2'),(table(),20,3,'1,2'),(table(),0,10,'1,2'),(table(),20,10,'-')]
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for data,budget,cap,gids in cases:f.write(data.hex()+f'|{budget}|{cap}|{gids}\n')
PY
MORX5_TABLE_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_type5_table/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_type5_table/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s morx type-5 table cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
