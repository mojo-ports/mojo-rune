#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/headers.txt" <<'PY'
import struct
for version in (0,1,2,3,4,0x0201,0xffff):
    for count in (0,1,0x10203040,0xffffffff):
        print(struct.pack('>HHI',version,0,count).hex())
for data in (b'\0',b'\0\2\0\0\0\0\0'):
    print(data.hex())
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_header/Cargo.toml < "$work_dir/headers.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_header/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/headers.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT morx header cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
