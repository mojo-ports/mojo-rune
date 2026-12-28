#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,sys
src=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/feat.rs').read_text().splitlines()
blocks=[]
for name in ('pub(crate) fn has_ranged_aat_feature','const fn ot_tag_to_aat'):
    start=next(i for i,line in enumerate(src) if line.startswith(name))
    depth=0;seen=False
    for i in range(start,len(src)):
        depth+=src[i].count('{')-src[i].count('}')
        seen|='{' in src[i]
        if seen and depth==0:end=i+1;break
    blocks.extend(src[start:end]+[''])
pathlib.Path(sys.argv[1],'ranged_feature.rs').write_text('\n'.join(blocks)+'\n')
cases=['liga,1','liga,0','zzzz,0','liga,1;zzzz,0','liga,1;tnum,0','ss01,0','ss00,0','ss20,0','ss21,0','zzzz,1;smcp,0','calt,1;frac,0']
with open(pathlib.Path(sys.argv[1],'cases.txt'),'w') as f:
    for row in cases:f.write(row+'\n')
PY
RANGED_FEATURE_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_ranged_feature_detect/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_ranged_feature_detect/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s ranged AAT feature detection cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
