#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/records.txt" <<'PY'
import struct
records=[struct.pack('>HHII',1,2,0x10203040,0x50607080),struct.pack('>HHII',0,1,0xffffffff,0)]
for raw in (b''.join(records),b''.join(records)+b'xyz',b'12345678901'):
    for i in range(4):print(raw.hex()+f'|{i}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_feature_record/Cargo.toml < "$work_dir/records.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_feature_record/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/records.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT morx feature record cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
