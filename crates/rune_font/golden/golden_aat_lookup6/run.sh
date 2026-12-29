#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/lookup.txt" <<'PY'
import struct
def make(gid=5, point=0, unit=4, count=3, bad=''):
    # Format 6 lookup: 3 sorted glyph/value pairs, values are glyph-data offsets.
    header=struct.pack('>HHHHHH', 6, unit, count, 8, 1, 0)
    records=struct.pack('>HHHHHH', 1, 0, 5, 12, 9, 20)
    lookup=header+records
    glyphs=struct.pack('>IhhhhIhhI', 2, 11,-12,21,-22,1,31,-32,0)
    data=bytearray(struct.pack('>HHII', 0,0,12,12+len(lookup))+lookup+glyphs)
    if bad=='short': data=data[:9]
    if bad=='unit': data[14:16]=struct.pack('>H', 2)
    return bytes(data), f'{gid},{point}'
cases=[make(g,p) for g,p in ((1,0),(1,1),(5,0),(5,1),(5,2),(9,0),(3,0),(0,0))]
cases += [make(5,0,bad='short'),make(5,0,bad='unit')]
for data,q in cases: print(data.hex()+'|'+q)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_lookup6/Cargo.toml < "$work_dir/lookup.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_lookup6/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/lookup.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT format-6 lookup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
