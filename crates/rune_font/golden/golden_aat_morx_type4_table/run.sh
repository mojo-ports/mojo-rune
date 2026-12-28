#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
state=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
s=next(i for i,line in enumerate(state) if line.startswith('pub(crate) fn lookup_u16'))
e=next(i for i,line in enumerate(state) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup_u16.rs').write_text('\n'.join(state[s:e])+'\n')
morx=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/morx.rs').read_text().splitlines()
s=next(i for i,line in enumerate(morx) if line.startswith('fn apply_non_contextual'))
depth=0;seen=False
for i in range(s,len(morx)):
    depth+=morx[i].count('{')-morx[i].count('}')
    seen|='{' in morx[i]
    if seen and depth==0:e=i+1;break
pathlib.Path(sys.argv[1],'apply_non_contextual.rs').write_text('\n'.join(morx[s:e])+'\n')
def table(default=1,subflags=1,kind=4,features=0,version=2):
    lookup=struct.pack('>HHHH',0,0,5,6)
    sub=struct.pack('>III',12+len(lookup),kind,subflags)+lookup
    chain=struct.pack('>IIII',default,16+features*12+len(sub),features,1)+b'\0'*(features*12)+sub
    return struct.pack('>HHI',version,0,1)+chain
cases=[(table(),20,'1,2'),(table(default=0),20,'1,2'),(table(subflags=2),20,'1,2'),(table(kind=1),20,'1,2'),(table(features=1),20,'1,2'),(table(),1,'1,2'),(table(),20,'1,99'),(table(),20,'-'),(table(version=1),20,'1,2')]
for data,budget,gids in cases: print(data.hex()+f'|{budget}|{gids}')
PY
MORX_TYPE4_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_type4_table/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_type4_table/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s minimal morx type-4 table cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
