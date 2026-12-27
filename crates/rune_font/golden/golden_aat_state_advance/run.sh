#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import itertools, pathlib, sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
start=next(i for i,line in enumerate(src) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
fn=next(i for i,line in enumerate(src) if line.startswith('pub(crate) fn advance_state'))
depth=0; seen=False; end=None
for i in range(fn,len(src)):
    depth += src[i].count('{')-src[i].count('}')
    seen |= '{' in src[i]
    if seen and depth==0: end=i+1; break
pathlib.Path(sys.argv[1],'advance_state.rs').write_text('\n'.join(src[start:end])+'\n')
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    cases=set()
    for state,idx,steps,new,dont,eot in itertools.product((0,4),(0,9),(0,7,8),(0,5),(0,1),(0,1)):
        cases.add((state,idx,steps,new,dont,eot))
    cases.update([(2,10,8,3,1,1),(2,10,9,3,1,1),(2,10,0,2,0,1),(2,10,0,3,1,0)])
    for row in sorted(cases): f.write(','.join(map(str,row))+'\n')
PY
STATE_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_state_advance/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_state_advance/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT state advance cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
