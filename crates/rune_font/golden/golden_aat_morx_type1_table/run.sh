#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import struct,sys
def u16(x): return struct.pack('>H',x)
def u32(x): return struct.pack('>I',x)
def body(mapping=(3,4,5),bad=False,bad_subst=False):
    # STX header (entry size 8) then a format-8 class lookup.
    stx=bytearray(u32(3)+u32(20)+u32(30)+u32(42))
    table_off=66
    stx+=u32(table_off)
    stx+=u16(8)+u16(1)+u16(2)+u16(2)+u16(2)
    stx+=struct.pack('>HHHHHH',0,0,1,0,0,2)
    stx+=u16(0)+u16(0)+u16(0xffff)+u16(0xffff)
    stx+=u16(1)+u16(0x8000)+u16(0xffff)+u16(0)
    stx+=u16(1)+u16(0)+u16(0)+u16(0)
    stx+=u32(4)
    stx+=u16(8)+u16(1)+u16(len(mapping))+b''.join(u16(x) for x in mapping)
    if bad: stx=stx[:19]
    if bad_subst: stx[16:20]=u32(len(stx)+10)
    return stx
def table(kind=1,default=1,subflags=1,features=0,coverage_extra=0,bad=False,bad_subst=False,mapping=(3,4,5)):
    b=body(mapping=mapping,bad=bad,bad_subst=bad_subst)
    sub=u32(12+len(b))+u32(kind|coverage_extra)+u32(subflags)+b
    chain=u32(default)+u32(16+features*12+len(sub))+u32(features)+u32(1)+b'\0'*(features*12)+sub
    return struct.pack('>HHI',2,0,1)+chain
cases=[(table(),30,'1,2'),(table(mapping=(3,0xffff,5)),30,'1,2'),(table(),1,'1,2'),(table(),0,'1,2'),(table(default=0),30,'1,2'),(table(subflags=2),30,'1,2'),(table(kind=0),30,'1,2'),(table(features=1),30,'1,2'),(table(coverage_extra=0x80000000),30,'1,2'),(table(bad=True),30,'1,2'),(table(bad_subst=True),30,'1,2'),(table(),30,'-')]
for data,budget,gids in cases: print(data.hex()+f'|{budget}|{gids}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_type1_table/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_type1_table/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s minimal morx type-1 table cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
