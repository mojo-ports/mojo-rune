#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/lookup.txt" <<'PY'
import struct
def make(gid=0, point=0, count=4, bad=''):
    lookup=struct.pack('>H',0)+b''.join(struct.pack('>H',v) for v in (0,12,20,65535)[:count])
    glyphs=struct.pack('>IhhhhIhhI',2,11,-12,21,-22,1,31,-32,0)
    data=bytearray(struct.pack('>HHII',0,0,12,12+len(lookup))+lookup+glyphs)
    if bad=='short': data=data[:9]
    if bad=='format': data[12:14]=struct.pack('>H',2)
    return bytes(data),f'{gid},{point}'
cases=[make(g,p) for g,p in ((0,0),(0,1),(1,0),(1,1),(2,0),(3,0),(4,0),(8,0))]
cases += [make(0,0,bad='short'),make(0,0,bad='format')]
for data,q in cases: print(data.hex()+'|'+q)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_lookup0/Cargo.toml < "$work_dir/lookup.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_lookup0/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/lookup.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT format-0 lookup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
