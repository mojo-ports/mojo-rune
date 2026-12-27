#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/tables.txt" <<'PY'
import struct
def table(version=0x10000, records=(), trailer=b''):
    head = struct.pack('>IHHI', version, len(records), 0, 0)
    recs = b''.join(struct.pack('>HHIHH', ft, count, offset, flags, 0) for ft,count,offset,flags in records)
    return head + recs + trailer
def settings(vals):
    return b''.join(struct.pack('>HH', selector, 0) for selector in vals)
cases = [
    (table(records=[(2,2,36,0x8000),(7,3,44,0x4002)], trailer=settings([3,5,8,11,13])), '1,2,7,8'),
    (table(records=[(9,2,36,0x40ff)], trailer=settings([4,6])), '9,65535'),
    (b'\0\1\0', '1'),
    (table(version=0x20000, records=[]), '1'),
    (table(records=[(1,1,24,0)], trailer=b''), '1'),
    (table(records=[(4,0,24,0x8000)], trailer=b''), '4'),
    (table(records=[(5,1,65535,0x4000)], trailer=b''), '5'),
]
for data, ids in cases:
    print(data.hex() + '|' + ids)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_feat_table/Cargo.toml < "$work_dir/tables.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_feat_table/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/tables.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT feat table cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
