#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
golden=crates/rune_font/golden/golden_use_syllable_masks
source=upstream/src/crates/rune-font/src/ot/complex

# Compile the actual upstream stage helpers and their small dependencies.
awk '
    /^#\[derive/ { copy = 1 }
    /^\/\/\/ Segments/ { exit }
    copy { print }
' "$source/use_shaper/syllable.rs" > "$work_dir/use_syllable_masks.rs"
awk '
    /^pub\(super\) mod cat/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' "$source/use_shaper/table.rs" >> "$work_dir/use_syllable_masks.rs"
awk '
    /^pub mod glyph_mask/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' "$source/mod.rs" >> "$work_dir/use_syllable_masks.rs"
awk '
    /^pub\(super\) fn setup_rphf_mask/ { copy = 1 }
    /^\/\/\/ Inserts .*dotted circles/ { exit }
    copy { print }
' "$source/use_shaper/reorder.rs" >> "$work_dir/use_syllable_masks.rs"
sed 's/pub(super) //g' "$work_dir/use_syllable_masks.rs" > "$work_dir/oracle.rs"
mv "$work_dir/oracle.rs" "$work_dir/use_syllable_masks.rs"
USE_SYLLABLE_MASKS_ORACLE_DIR="$work_dir" rustc --edition=2024 -O -A dead_code \
    "$golden/main.rs" -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    "$golden/main.mojo" -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s USE syllable mask cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
