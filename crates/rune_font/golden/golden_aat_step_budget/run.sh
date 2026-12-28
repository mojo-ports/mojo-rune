#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/mod.rs').read_text().splitlines()
start=next(i for i,line in enumerate(src) if line.startswith('pub(crate) const fn step_budget'))
depth=0;seen=False
for i in range(start,len(src)):
    depth+=src[i].count('{')-src[i].count('}')
    seen|='{' in src[i]
    if seen and depth==0:end=i+1;break
pathlib.Path(sys.argv[1],'step_budget.rs').write_text('\n'.join(src[start:end])+'\n')
maximum=(1<<64)-1
cases=[0,1,2,63,64,256,100000,(maximum-4096)//64,(maximum-4096)//64+1,maximum]
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for value in cases:f.write(str(value)+'\n')
PY
AAT_BUDGET_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_step_budget/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_step_budget/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT step budget cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
