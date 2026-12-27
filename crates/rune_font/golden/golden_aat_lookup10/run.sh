#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/lookup.txt" <<'PY'
import struct
def make(unit=2, gid=5, point=0, bad=''):
    values={1:0, 5:12, 9:20}
    lookup=struct.pack('>HHHH',10,unit,1,9)
    for g in range(1,10):
        value=values.get(g,0xffff)
        if unit==1: lookup += struct.pack('>B',value & 255)
        elif unit==2: lookup += struct.pack('>H',value)
        else: lookup += struct.pack('>I',0x12340000 | value)
    glyphs=struct.pack('>IhhhhIhhI',2,11,-12,21,-22,1,31,-32,0)
    data=bytearray(struct.pack('>HHII',0,0,12,12+len(lookup))+lookup+glyphs)
    if bad=='short': data=data[:9]
    if bad=='unit': data[14:16]=struct.pack('>H',3)
    return bytes(data), f'{gid},{point}'
cases=[make(unit,g,p) for unit in (1,2,4) for g,p in ((1,0),(5,1),(9,0),(0,0),(10,0))]
cases += [make(3,5,0,'unit'),make(2,5,0,'short')]
for data,q in cases: print(data.hex()+'|'+q)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_lookup10/Cargo.toml < "$work_dir/lookup.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_lookup10/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/lookup.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT format-10 lookup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
