#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/lookup.txt" <<'PY'
import struct
def make(gid=5, point=0, unit=6, declared=3, bad=''):
    records=struct.pack('>HHHHHHHHH', 3,1,0, 6,5,12, 9,9,20)
    if unit > 6: records=b''.join(records[i:i+6]+b'\0\0' for i in range(0,len(records),6))
    lookup=struct.pack('>HHHHHH',2,unit,declared,6,1,0)+records
    glyphs=struct.pack('>IhhhhIhhI',2,11,-12,21,-22,1,31,-32,0)
    data=bytearray(struct.pack('>HHII',0,0,12,12+len(lookup))+lookup+glyphs)
    if bad=='short': data=data[:9]
    if bad=='unit': data[14:16]=struct.pack('>H',5)
    if bad=='declared': data[16:18]=struct.pack('>H',20)
    return bytes(data), f'{gid},{point}'
cases=[make(g,p) for g,p in ((1,0),(3,1),(4,0),(5,0),(6,0),(7,0),(9,0),(10,0),(0,0))]
cases += [make(5,0,bad='short'),make(5,0,bad='unit'),make(9,0,bad='declared')]
for data,q in cases: print(data.hex()+'|'+q)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_lookup2/Cargo.toml < "$work_dir/lookup.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_lookup2/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/lookup.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT format-2 lookup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
