#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/chains.txt" <<'PY'
import struct
def sub(n,c,f,tail=b''):return struct.pack('>III',n,c,f)+tail
def chain(features,subs,declared_len=None,nsubs=None):
    feature_data=b''.join(struct.pack('>HHII',1,i,1<<i,0xffffffff) for i in range(features))
    body=feature_data+b''.join(subs)
    length=16+len(body) if declared_len is None else declared_len
    return struct.pack('>IIII',0,length,features,len(subs) if nsubs is None else nsubs)+body
cases=[
 (chain(1,[sub(12,4,1),sub(16,0x80000001,2,b'xxxx')]),0),
 (chain(1,[sub(12,4,1),sub(16,0x80000001,2,b'xxxx')]),1),
 (chain(0,[sub(12,7,9)]),0),
 (chain(0,[sub(12,7,9)]),1),
 (chain(0,[sub(11,7,9)]),0),
 (chain(0,[sub(20,7,9,b'xx')]),0),
 (chain(0,[sub(12,7,9)],nsubs=2),1),
 (chain(0,[sub(12,7,9)],declared_len=20),0),
 (b'\0'*10,0),
]
for data,i in cases:print(data.hex()+f'|{i}')
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_chain_subtable/Cargo.toml < "$work_dir/chains.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_chain_subtable/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/chains.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT morx chain subtable cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
