#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import struct,sys
def u16(x):return struct.pack('>H',x&0xffff)
def u32(x):return struct.pack('>I',x&0xffffffff)
def body(flags=0x21,curr=1,mark=0,actions=(8,9),bad=False):
    b=bytearray(u32(3)+u32(20)+u32(30)+u32(42)+u32(66))
    b+=u16(8)+u16(1)+u16(2)+u16(2)+u16(2)
    b+=struct.pack('>HHHHHH',0,0,1,0,0,2)
    b+=u16(0)+u16(0)+u16(0xffff)+u16(0xffff)
    b+=u16(1)+u16(0x8000)+u16(0xffff)+u16(0xffff)
    b+=u16(1)+u16(flags)+u16(curr)+u16(mark)
    for value in actions:b+=u16(value)
    if bad:b=b[:19]
    return bytes(b)
cases=[(body(),20,10,'1,2'),(body(flags=0x0c21),20,10,'1,2'),(body(flags=1,curr=0xffff,mark=0),20,10,'1,2'),(body(flags=0x20,curr=0,mark=0xffff,actions=(8,)),20,10,'1,2'),(body(actions=(0xffff,9)),20,10,'1,2'),(body(flags=1,curr=0xffff,mark=8),20,10,'1,2'),(body(),20,3,'1,2'),(body(),1,10,'1,2'),(body(bad=True),20,10,'1,2'),(body(),20,10,'-')]
for data,budget,cap,gids in cases:print(data.hex()+f'|{budget}|{cap}|{gids}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_type5_apply/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_type5_apply/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s morx type-5 insertion cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
