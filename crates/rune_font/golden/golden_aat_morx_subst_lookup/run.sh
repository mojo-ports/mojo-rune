#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,struct,sys
state=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
s=next(i for i,line in enumerate(state) if line.startswith('pub(crate) fn lookup_u16'))
e=next(i for i,line in enumerate(state) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup.rs').write_text('\n'.join(state[s:e])+'\n')
morx=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/morx.rs').read_text().splitlines()
s=next(i for i,line in enumerate(morx) if line.startswith('fn lookup_subst_table'))
depth=0;seen=False
for i in range(s,len(morx)):
    depth += morx[i].count('{')-morx[i].count('}')
    seen |= '{' in morx[i]
    if seen and depth==0: e=i+1; break
pathlib.Path(sys.argv[1],'lookup_subst_table.rs').write_text('\n'.join(morx[s:e])+'\n')
look0=struct.pack('>HHHH',0,21,22,23)
look8=struct.pack('>HHHHHH',8,5,3,10,11,12)
base=struct.pack('>II',8,8+len(look0))+look0+look8
cases=[(base,0,0),(base,0,2),(base,1,1),(base,1,7),(base,2,0),(base,65535,0)]
bad=struct.pack('>I',65535)
cases += [(bad,0,0),(b'\0\0',0,0),(struct.pack('>I',4)+b'xx'+b'\0\0',0,0)]
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for data,ti,gid in cases: f.write(data.hex()+f'|{ti}|{gid}\n')
PY
SUBST_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_subst_lookup/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_subst_lookup/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT contextual subst lookup cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
