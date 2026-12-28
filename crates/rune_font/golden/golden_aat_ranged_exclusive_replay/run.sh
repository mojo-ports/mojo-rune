#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
source = pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/feat.rs').read_text().splitlines()
start = next(i for i, line in enumerate(source) if line.startswith('pub(crate) fn resolve_chain_flags'))
depth = 0
seen = False
for index in range(start, len(source)):
    depth += source[index].count('{') - source[index].count('}')
    seen |= '{' in source[index]
    if seen and depth == 0:
        end = index + 1
        break
root.joinpath('resolve_chain_flags.rs').write_text('\n'.join(source[start:end]) + '\n')
PY
AAT_RANGE_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
  --manifest-path crates/rune_font/golden/golden_aat_ranged_exclusive_replay/Cargo.toml > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
  pixi run mojo build --target-accelerator=none --Werror -I crates -I port \
  crates/rune_font/golden/golden_aat_ranged_exclusive_replay/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched the adjacent exclusive-selector range case.\n'
