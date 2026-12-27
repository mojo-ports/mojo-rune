#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/lookup.txt" <<'PY'
import struct
def make(gid=5, point=0, unit=6, declared=2, bad=''):
    records=struct.pack('>HHHHHH',3,1,24,6,5,30)
    if unit>6:
        records=struct.pack('>HHHxxHHHxx',3,1,24,6,5,30)
    arrays=struct.pack('>HHHHH',0,0,0,12,20)
    lookup=struct.pack('>HHHHHH',4,unit,declared,6,1,0)+records+arrays
    glyphs=struct.pack('>IhhhhIhhI',2,11,-12,21,-22,1,31,-32,0)
    data=bytearray(struct.pack('>HHII',0,0,12,12+len(lookup))+lookup+glyphs)
    if bad=='short': data=data[:9]
    if bad=='unit': data[14:16]=struct.pack('>H',5)
    if bad=='array': data[34:36]=struct.pack('>H',65530)
    if bad=='declared': data[16:18]=struct.pack('>H',50)
    return bytes(data),f'{gid},{point}'
cases=[make(g,p) for g,p in ((1,0),(3,1),(4,0),(5,0),(6,0),(7,0),(9,0),(10,0),(0,0))]
cases += [make(5,0,bad='short'),make(5,0,bad='unit'),make(9,0,bad='array'),make(9,0,bad='declared')]
for data,q in cases: print(data.hex()+'|'+q)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_lookup4/Cargo.toml < "$work_dir/lookup.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_lookup4/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/lookup.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT format-4 lookup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
