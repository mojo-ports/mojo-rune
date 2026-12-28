#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
s=next(i for i,line in enumerate(src) if line.startswith('pub(crate) fn lookup_u16'))
e=next(i for i,line in enumerate(src) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup.rs').write_text('\n'.join(src[s:e])+'\n')
tables=[
 (struct.pack('>HIIII',0,0x12345678,0xffffffff,9,0x80000000),[0,1,2,3,65535]),
 (struct.pack('>HHHHHH',2,8,2,8,1,0)+struct.pack('>HHIHHI',3,1,0x12345678,6,5,0xffffffff),[1,3,4,5,6,7]),
 (struct.pack('>HHHHHH',4,6,2,6,1,0)+struct.pack('>HHHHHH',3,1,24,6,5,32)+struct.pack('>IIIII',1,2,0xdeadbeef,0xffffffff,7),[1,2,3,5,6]),
 (struct.pack('>HHHHHH',6,6,2,12,1,0)+struct.pack('>H I H I',1,0x12345678,5,0xffffffff),[1,2,5,65535]),
 (struct.pack('>HHHHHH',8,2,3,1,0xffff,7),[1,2,3,4,65535]),
]
for unit,vals in ((1,[1,2,255]),(2,[1,0x1234,0xffff]),(4,[1,0x12345678,0xffffffff])):
    tables.append((struct.pack('>HHHH',10,unit,2,len(vals))+b''.join(v.to_bytes(unit,'big') for v in vals),[1,2,3,4,65535]))
tables.append((b'\0',[0]))
tables.extend((table,[1]) for table in (
    struct.pack('>H',2),
    struct.pack('>HHHHHH',2,0,1,1,0,0),
    struct.pack('>HHHHHH',4,6,1,1,0,0),
    struct.pack('>HHHHHH',6,0,1,1,0,0),
    struct.pack('>H',8),
    struct.pack('>HHHH',10,3,1,1),
))
for table,gids in tables:
    for gid in gids:print(table.hex()+f'|{gid}')
PY
LOOKUP32_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_lookup_u32/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_lookup_u32/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT u32 lookup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
