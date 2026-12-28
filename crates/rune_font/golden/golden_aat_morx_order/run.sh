#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,sys
cases=[(0,0,'11,22,33'),(0x40000000,0,'11,22,33'),(0x40000000,1,'11,22,33'),(0x50000000,0,'11,22,33'),(0x80000000,0,'11,22,33'),(0xa0000000,0,'11,22,33'),(0,1,'11,22,33'),(0x10000000,1,'11,22,33'),(0x40000000,0,'11'),(0x40000000,0,'-')]
pathlib.Path(sys.argv[1],'cases.txt').write_text(''.join(f'{cov:08x}|{rtl}|{gids}\n' for cov,rtl,gids in cases))
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_morx_order/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_morx_order/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s morx coverage-order cases with all GlyphInfo fields.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
