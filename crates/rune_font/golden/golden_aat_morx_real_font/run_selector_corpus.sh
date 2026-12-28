#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
fixture="$repo_root/crates/rune_font/golden/golden_aat_morx_real_font"
font="${APPLE_CHANCERY_FONT:-/System/Library/Fonts/Supplemental/Apple Chancery.ttf}"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$repo_root"
if [[ ! -f "$font" ]]; then
    echo "Apple Chancery font not found: $font" >&2
    exit 2
fi
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none --Werror -I crates \
    crates/rune_font/golden/golden_aat_morx_real_font/mojo.mojo -o "$work_dir/mojo"

for setting in "liga 0" "dlig 1" "swsh 1" "tnum 1"; do
    read -r feature value <<< "$setting"
    input_font="$font"
    if [[ "$feature" == "tnum" ]]; then
        input_font="$work_dir/apple_chancery_feat_type6_exclusive.ttf"
        python3 "$fixture/patch_feat_exclusive.py" "$font" "$input_font"
    fi
    expected="$fixture/rust_${feature}_${value}.txt"
    CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
        --manifest-path crates/rune_font/golden/golden_aat_morx_real_font/Cargo.toml \
        -- "$input_font" latn "$feature" "$value" \
        @crates/rune_font/golden/golden_aat_morx_real_font/latin_morx.txt \
        > "$work_dir/rust.txt"
    if [[ "${UPDATE_RUST_GOLDEN:-0}" == "1" ]]; then
        cp "$work_dir/rust.txt" "$expected"
    elif ! cmp -s "$expected" "$work_dir/rust.txt"; then
        echo "Rust output differs from checked-in oracle: $expected" >&2
        exit 1
    fi
    if [[ "${SKIP_MOJO_COMPARE:-0}" == "1" ]]; then
        printf 'Rust golden verified: %s=%s (%s strings).\n' "$feature" "$value" \
            "$(wc -l < "$fixture/latin_morx.txt" | tr -d ' ')"
        continue
    fi
    "$work_dir/mojo" "$input_font" latn "$feature" "$value" \
        @crates/rune_font/golden/golden_aat_morx_real_font/latin_morx.txt \
        > "$work_dir/mojo.txt"
    if ! cmp -s "$expected" "$work_dir/mojo.txt"; then
        echo "Mojo selector output differs from Rust oracle: $feature=$value" >&2
        python3 - "$expected" "$work_dir/mojo.txt" <<'PY'
import pathlib, sys
for name, path in (("Rust", sys.argv[1]), ("Mojo", sys.argv[2])):
    print(f"{name} first output lines:")
    print("\n".join(pathlib.Path(path).read_text().splitlines()[:18]))
PY
        exit 1
    fi
    printf 'Rust/Mojo matched: %s=%s (%s strings).\n' "$feature" "$value" \
        "$(wc -l < "$fixture/latin_morx.txt" | tr -d ' ')"
done
