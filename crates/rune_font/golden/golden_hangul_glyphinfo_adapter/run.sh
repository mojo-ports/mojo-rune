#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
golden=crates/rune_font/golden/golden_hangul_glyphinfo_adapter

awk '
    /^const S_BASE:/ { copy = 1 }
    /^\/\/\/ Returns .*Hangul .*GSUB/ { exit }
    copy { print }
' upstream/src/crates/rune-font/src/ot/complex/hangul.rs > "$work_dir/hangul_preprocess.rs"
awk '
    /^pub mod glyph_mask/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/mod.rs >> "$work_dir/hangul_preprocess.rs"
HANGUL_PREPROCESS_ORACLE_DIR="$work_dir" rustc --edition=2024 -O \
    "$golden/main.rs" -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo run --target-accelerator=none --Werror -I crates \
    "$golden/main.mojo" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo match for decomposed Hangul U+1107 U+1165 U+11BB.\n'
