#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/features.txt" <<'PY'
import struct
def feat(records):
    header=struct.pack('>IHHI',0x10000,len(records),0,0)
    offset=12+12*len(records)
    body=b''; recs=b''
    for ft,flags in records:
        recs+=struct.pack('>HHIHH',ft,1,offset,flags,0)
        body+=struct.pack('>HH',1,0);offset+=4
    return (header+recs+body).hex()
no=feat([])
override=feat([(1,0x8000),(6,0),(10,0x8000)])
bad='00010000'
cases=[('liga',1,''),('liga',0,''),('tnum',1,''),('tnum',0,''),('liga',1,override),('liga',0,override),('tnum',1,override),('tnum',0,override),('sups',1,override),('ss01',1,no),('zzzz',1,''),('calt',0,bad)]
for tag,val,table in cases:print(f'{tag}|{val}|{table}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_feature_override/Cargo.toml < "$work_dir/features.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_feature_override/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/features.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT feature exclusivity cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
