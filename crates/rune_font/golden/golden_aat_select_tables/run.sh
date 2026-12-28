#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/mod.rs').read_text().splitlines()
start=next(i for i,line in enumerate(src) if line.startswith('pub(crate) const fn select_aat_tables'))
depth=0;seen=False
for i in range(start,len(src)):
    depth+=src[i].count('{')-src[i].count('}')
    seen|='{' in src[i]
    if seen and depth==0:end=i+1;break
pathlib.Path(sys.argv[1],'select_aat_tables.rs').write_text('\n'.join(src[start:end])+'\n')
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for bits in range(16):f.write(str(bits)+'\n')
PY
AAT_SELECT_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_select_tables/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_select_tables/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT table selection cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
