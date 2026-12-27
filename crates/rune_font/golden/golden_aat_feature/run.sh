#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - > "$work_dir/features.txt" <<'PY'
from itertools import product
tags = ["rlig", "liga", "dlig", "clig", "hlig", "tnum", "pnum", "sups", "subs", "ordn", "afrc", "frac", "zero", "trad", "smpl", "jp78", "jp83", "jp90", "jp04", "hojo", "nlck", "onum", "lnum", "pwid", "fwid", "hwid", "twid", "qwid", "ruby", "ital", "calt", "swsh", "cswh", "smcp", "c2sc"]
tags += ["ss" + str(n).zfill(2) for n in range(1, 22)]
tags += ["zzzz"]
for tag, value in product(tags, (0, 1, 4)):
    print(tag, value)
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_feature/Cargo.toml < "$work_dir/features.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_feature/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/features.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT selector mappings.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
