#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,struct,sys
state=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
start=next(i for i,line in enumerate(state) if line.startswith('pub(crate) fn lookup_u16'))
end=next(i for i,line in enumerate(state) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup.rs').write_text('\n'.join(state[start:end])+'\n')
morx=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/morx.rs').read_text().splitlines()
start=next(i for i,line in enumerate(morx) if line.startswith('fn apply_non_contextual'))
depth=0;seen=False;end=None
for i in range(start,len(morx)):
    depth += morx[i].count('{')-morx[i].count('}')
    seen |= '{' in morx[i]
    if seen and depth==0: end=i+1; break
pathlib.Path(sys.argv[1],'non_contextual.rs').write_text('\n'.join(morx[start:end])+'\n')
lookup0=struct.pack('>HHHHHH',0,20,30,65535,40,50)
lookup2=struct.pack('>HHHHHH',2,6,1,6,1,0)+struct.pack('>HHH',3,1,20)
lookup6=struct.pack('>HHHHHH',6,4,2,8,1,0)+struct.pack('>HHHH',1,20,2,65535)
cases=[([0,1,2,3,4],lookup0,99),([0,1,2,3,4],lookup0,2),([1,2,3,4],lookup2,3),([1,2,3],lookup6,99),([1,2,3],b'\0\1',99),([65535,1],lookup6,1),([],lookup0,5)]
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for gids,table,budget in cases:
        f.write(','.join(map(str,gids))+'|'+table.hex()+'|'+str(budget)+'\n')
PY
NONCTX_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_non_contextual/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_non_contextual/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT non-contextual cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
