#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/anchors.txt" <<'PY'
import struct
def make(version=0, lookup_offset=12, glyph_offset=20, bad=''):
    if bad == 'short': return b'\0\0\0'
    if bad == 'version': version = 1
    lookup = struct.pack('>HHHH', 0, 0, 12, 20)
    glyphs = struct.pack('>IhhhhIhh', 2, 10, -20, 30, 40, 1, -7, 9)
    data = bytearray(struct.pack('>HHII', version, 0, lookup_offset, glyph_offset))
    data += lookup + glyphs
    if bad == 'lookup': data[4:8]=struct.pack('>I', 65535)
    if bad == 'glyph': data[8:12]=struct.pack('>I', 65535)
    return bytes(data)
cases=[(make(), f'{gid},{point}') for gid,point in ((0,0),(0,1),(0,2),(1,0),(1,1),(2,0),(3,0))]
cases += [(make(bad='short'),'0,0'),(make(bad='version'),'0,0'),(make(bad='lookup'),'0,0'),(make(bad='glyph'),'0,0')]
for data,query in cases: print(data.hex()+'|'+query)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_ankr/Cargo.toml < "$work_dir/anchors.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_ankr/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/anchors.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT ankr queries.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
