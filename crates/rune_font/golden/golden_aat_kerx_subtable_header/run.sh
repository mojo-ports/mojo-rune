#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/cases.txt" <<'PY'
import struct
def sub(length=12,cov=0,tuples=0,tail=b''):return struct.pack('>III',length,cov,tuples)+tail
cases=[(sub(),0),(sub(12,0x10000002,3),0),(b'prefix!!'+sub(16,0x40000006,2,b'abcd'),8),(sub(11,0,0),0),(sub(40,0,0),0),(sub()[:4],0),(sub()[:8],0),(sub()[:11],0),(sub(12,0,0),1),(sub(12,0,0),999)]
for data,off in cases:print(data.hex()+f'|{off}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_subtable_header/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_subtable_header/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx subtable-header cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
