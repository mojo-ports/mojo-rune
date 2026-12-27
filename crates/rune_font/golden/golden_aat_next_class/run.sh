#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib, struct, sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
start=next(i for i,line in enumerate(src) if line.startswith('pub(crate) fn lookup_u16'))
end=next(i for i,line in enumerate(src) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup.rs').write_text('\n'.join(src[start:end])+'\n')
def fmt0(vals): return struct.pack('>H',0)+b''.join(struct.pack('>H',v) for v in vals)
def fmt2(): return struct.pack('>HHHHHH',2,6,2,6,1,0)+struct.pack('>HHHHHH',3,1,2,6,5,1)
def fmt4(): return struct.pack('>HHHHHH',4,6,2,6,1,0)+struct.pack('>HHHHHH',3,1,24,6,5,30)+struct.pack('>HHHHH',2,2,2,1,1)
def fmt6(): return struct.pack('>HHHHHH',6,4,2,8,1,0)+struct.pack('>HHHH',1,2,5,1)
def fmt8(): return struct.pack('>HHH',8,1,4)+struct.pack('>HHHH',2,9,1,11)
def fmt10(): return struct.pack('>HHHH',10,2,1,4)+struct.pack('>HHHH',2,9,1,11)
cases=[]
for table,gids,n in [(fmt0([2,9,1,8]),[0,1,2,3,4,65535],10),(fmt2(),[1,3,4,5,6,7],10),(fmt4(),[1,2,3],10),(fmt6(),[1,5,7],10),(fmt8(),[0,1,2,3,4],10),(fmt10(),[1,2,3,4],10),(b'\0', [0],10)]:
    for idx in range(len(gids)+1):
        for emit in (0,1):
            cases.append((table,n,gids,idx,emit))
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for table,n,gids,idx,emit in cases:
        f.write(table.hex()+'|'+str(n)+'|'+','.join(map(str,gids))+'|'+str(idx)+'|'+str(emit)+'\n')
PY
LOOKUP_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_next_class/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_next_class/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT next-class cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
