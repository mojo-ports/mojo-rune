#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,struct,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
start=next(i for i,line in enumerate(src) if line.startswith('pub(crate) fn lookup_u16'))
end=next(i for i,line in enumerate(src) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup.rs').write_text('\n'.join(src[start:end])+'\n')
tables=[
    (struct.pack('>HHHHH',0,2,9,1,8),[0,1,2,3,4,65535]),
    (struct.pack('>HHHHHH',2,6,1,6,1,0)+struct.pack('>HHH',3,1,2),[1,2,3,4,65535]),
    (struct.pack('>HHHHHH',4,6,1,6,1,0)+struct.pack('>HHH',3,1,18)+struct.pack('>HHH',2,2,2),[1,2,3,4,65535]),
    (struct.pack('>HHHHHH',6,4,2,8,1,0)+struct.pack('>HHHH',1,2,5,9),[1,5,2,65535]),
    (struct.pack('>HHH',8,2,3)+struct.pack('>HHH',1,8,2),[1,2,3,4,65535]),
    (struct.pack('>HHHH',10,4,1,2)+struct.pack('>II',0x12340002,0x10000009),[1,2,3,65535]),
    (b'\0',[0,65535]),
]
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for table,gids in tables:
        for gid in gids:
            for limit in (2,10):
                f.write(table.hex()+f'|{limit}|{gid}\n')
PY
CLASS_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_class_of/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_class_of/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT class lookup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
