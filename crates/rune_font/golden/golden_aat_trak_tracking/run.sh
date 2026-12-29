#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/trak.txt" <<'PY'
import struct
def make(version=0x10000, fmt=0, tracks=((-1.0, (2, 4, 6)), (1.0, (6, 8, 10))), sizes=(8.0, 12.0, 16.0), bad=''):
    h=12
    entries=h+8
    size_off=entries+len(tracks)*8
    values_off=size_off+len(sizes)*4
    data=bytearray(struct.pack('>IHHHH', version, fmt, h, 0, 0))
    data += struct.pack('>HHI', len(tracks), len(sizes), size_off)
    for i,(track, values) in enumerate(tracks):
        data += struct.pack('>iHH', round(track*65536), 0, values_off+i*len(sizes)*2)
    for size in sizes: data += struct.pack('>i', round(size*65536))
    for _,values in tracks:
        for value in values: data += struct.pack('>h', value)
    if bad == 'short': return bytes(data[:7])
    if bad == 'offset': data[6:8]=struct.pack('>H', 65535)
    if bad == 'sizeoff': data[h+4:h+8]=struct.pack('>I', 65535)
    return bytes(data)
cases=[(make(), s) for s in ('4','8','10','12','14','16','20','-1')]
cases += [(make(version=0x20000), '12'), (make(fmt=1), '12'), (make(bad='short'), '12'), (make(bad='offset'), '12'), (make(bad='sizeoff'), '12')]
for data,size in cases: print(data.hex()+'|'+size)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_trak_tracking/Cargo.toml < "$work_dir/trak.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_trak_tracking/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/trak.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT trak tracking cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
