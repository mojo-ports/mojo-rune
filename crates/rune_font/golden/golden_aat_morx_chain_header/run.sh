#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/chains.txt" <<'PY'
import struct
def header(flags,length,nf,ns,tail=b''): return struct.pack('>IIII',flags,length,nf,ns)+tail
cases=[
 (header(0,16,0,0),0),
 (header(0x12345678,32,2,3,b'X'*16),0),
 (header(0xffffffff,16,0xffffffff,0xffffffff),0),
 (header(1,15,0,0),0),
 (header(1,40,0,0,b'X'*8),0),
 (header(1,16,0,0),1),
 (b'\0'*15,0),
 (b'\0'*16,99),
]
for data,off in cases: print(data.hex()+f'|{off}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_chain_header/Cargo.toml < "$work_dir/chains.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_chain_header/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/chains.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT morx chain header cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
