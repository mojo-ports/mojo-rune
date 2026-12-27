#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,struct,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
start=next(i for i,line in enumerate(src) if 'pub(crate) struct StxHeader' in line)-1
impl_start=next(i for i,line in enumerate(src) if line.startswith("impl<'a> StxHeader"))
depth=0; seen=False; end=None
for i in range(impl_start,len(src)):
    depth += src[i].count('{')-src[i].count('}')
    seen |= '{' in src[i]
    if seen and depth==0: end=i+1; break
pathlib.Path(sys.argv[1],'stx_header.rs').write_text('\n'.join(src[start:end])+'\n')
def make():
    classes=3
    class_table=struct.pack('>HHHH',0,1,2,1)
    state=struct.pack('>HHHHHH',0,1,2,3,4,5)
    entries=b''.join(struct.pack('>HHI',100+i,200+i,0xA0B0C000+i) for i in range(6))
    return struct.pack('>IIII',classes,16,26,38)+class_table+state+entries
rows=[(make(),6,0,0),(make(),8,1,2),(make(),4,1,1),(make(),6,1,4),(make(),6,2,0),(make(),6,3,0)]
for bad in ('short','classoff','stateoff','entryoff'):
    data=bytearray(make())
    if bad=='short': data=data[:15]
    elif bad=='classoff': data[4:8]=struct.pack('>I',65535)
    elif bad=='stateoff': data[8:12]=struct.pack('>I',65535)
    else: data[12:16]=struct.pack('>I',65535)
    rows.append((bytes(data),6,0,0))
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for data,size,state,cl in rows: f.write(data.hex()+f'|{size}|{state},{cl}\n')
PY
STX_PAYLOAD_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_stx_payload/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_stx_payload/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT STX entry payload cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
