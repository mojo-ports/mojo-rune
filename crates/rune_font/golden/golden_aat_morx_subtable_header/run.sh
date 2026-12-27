#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/subtables.txt" <<'PY'
import struct
def sub(length,cov,flags,tail=b''):return struct.pack('>III',length,cov,flags)+tail
rows=[(sub(12,0,0),0),(sub(20,0x80000004,0x12345678,b'X'*8),0),(sub(11,1,1),0),(sub(20,1,1,b'X'*3),0),(sub(12,0xffffffff,0xffffffff),0),(sub(12,1,2)+sub(12,3,4),12),(b'\0'*11,0),(sub(12,5,6),1)]
for data,off in rows:print(data.hex()+f'|{off}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_subtable_header/Cargo.toml < "$work_dir/subtables.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_subtable_header/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/subtables.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT morx subtable header cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
