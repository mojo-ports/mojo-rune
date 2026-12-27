#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib, struct, sys
root=pathlib.Path('.')
src=(root/'upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
start=next(i for i,line in enumerate(src) if 'pub(crate) struct StxHeader' in line)-1
impl_start=next(i for i,line in enumerate(src) if line.startswith("impl<'a> StxHeader"))
depth=0; seen=False; end=None
for i in range(impl_start,len(src)):
    depth += src[i].count('{')-src[i].count('}')
    seen |= '{' in src[i]
    if seen and depth==0:
        end=i+1; break
pathlib.Path(sys.argv[1], 'stx_header.rs').write_text('\n'.join(src[start:end])+'\n')
def make(classes=3, entry_size=6, state_offset=26, entry_offset=38, bad=''):
    if entry_size < 4: return bytes(16)
    class_table=struct.pack('>HHHH',0,1,2,1)
    state=struct.pack('>HHHHHH',0,1,2,3,4,5)
    entries=b''.join(struct.pack('>HHH',i+10,i+20,i+30) for i in range(6))
    data=bytearray(struct.pack('>IIII',classes,16,state_offset,entry_offset)+class_table+state+entries)
    if bad=='short': data=data[:15]
    if bad=='classoff': data[4:8]=struct.pack('>I',65535)
    if bad=='stateoff': data[8:12]=struct.pack('>I',65535)
    if bad=='entryoff': data[12:16]=struct.pack('>I',65535)
    if bad=='zero': data[0:4]=struct.pack('>I',0)
    if bad=='huge': data[0:4]=struct.pack('>I',65537)
    return bytes(data)
cases=[(make(),'0,0',6),(make(),'0,2',6),(make(),'1,1',6),(make(),'1,3',6),(make(),'2,0',6),(make(),'3,0',6),(make(),'0,0',3),(make(bad='short'),'0,0',6),(make(bad='classoff'),'0,0',6),(make(bad='stateoff'),'0,0',6),(make(bad='entryoff'),'0,0',6),(make(bad='zero'),'0,0',6),(make(bad='huge'),'0,0',6)]
with open(pathlib.Path(sys.argv[1], 'stx.txt'),'w') as f:
    for data,q,size in cases: f.write(data.hex()+f'|{size}|{q}\n')
PY
STX_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_stx/Cargo.toml < "$work_dir/stx.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_stx/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/stx.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT STXHeader cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
