#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/lookup.txt" <<'PY'
import struct
def make(gid=5, point=0, first=2, count=8, bad=''):
    vals={2:0, 3:12, 5:20, 8:24, 9:28}
    lookup=struct.pack('>HHH',8,first,count)+b''.join(struct.pack('>H',vals.get(g,65535)) for g in range(first,first+count))
    glyphs=struct.pack('>IhhhhIhhI',2,11,-12,21,-22,1,31,-32,0)
    data=bytearray(struct.pack('>HHII',0,0,12,12+len(lookup))+lookup+glyphs)
    if bad=='short': data=data[:9]
    if bad=='count': data[16:18]=struct.pack('>H',100)
    return bytes(data),f'{gid},{point}'
cases=[make(g,p) for g,p in ((2,0),(3,0),(5,1),(8,0),(9,0),(1,0),(10,0),(4,0))]
cases += [make(5,0,bad='short'),make(5,0,bad='count')]
for data,q in cases: print(data.hex()+'|'+q)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_lookup8/Cargo.toml < "$work_dir/lookup.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_lookup8/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/lookup.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT format-8 lookup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
