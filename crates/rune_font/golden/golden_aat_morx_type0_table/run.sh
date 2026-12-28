#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
def u16(x): return struct.pack('>H',x)
def u32(x): return struct.pack('>I',x)
def body(kind=0,reverse=False,malformed=False,verb=3):
    # STX class lookup format 8: glyph IDs 1 and 2 are class 2.
    classes=u32(3)+u32(16)+u32(26)+u32(38)
    lookup=u16(8)+u16(1)+u16(2)+u16(2)+u16(2)
    state=struct.pack('>HHHHHH',0,0,1,0,0,2)
    entries=u16(0)+u16(0)+u16(1)+u16(0x8000)+u16(1)+u16(0x2000|verb)
    result=classes+lookup+state+entries
    if malformed: result=result[:18]
    return result
def table(kind=0,default=1,subflags=1,features=0,coverage_extra=0,bad_body=False,verb=3):
    b=body(kind,bad_body,bad_body,verb)
    sub=u32(12+len(b))+u32(kind|coverage_extra)+u32(subflags)+b
    chain=u32(default)+u32(16+features*12+len(sub))+u32(features)+u32(1)+b'\0'*(features*12)+sub
    return struct.pack('>HHI',2,0,1)+chain
cases=[(table(),30,'1,2'),(table(),1,'1,2'),(table(default=0),30,'1,2'),(table(subflags=2),30,'1,2'),(table(kind=4),30,'1,2'),(table(features=1),30,'1,2'),(table(coverage_extra=0x80000000),30,'1,2'),(table(bad_body=True),30,'1,2'),(table(),30,'-')]
cases += [(table(verb=v),30,'1,3,3,3,2') for v in range(16)]
for data,budget,gids in cases: print(data.hex()+f'|{budget}|{gids}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_type0_table/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_type0_table/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s minimal morx type-0 table cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
