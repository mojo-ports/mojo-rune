#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 5 ]]; then
    echo "usage: $0 FONT_PATH SCRIPT_TAG FEATURE_TAG|- FEATURE_VALUE TEXT [TEXT ...]" >&2
    exit 2
fi

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$repo_root"
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
    --manifest-path crates/rune_font/golden/golden_aat_morx_real_font/Cargo.toml \
    -- "$@" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none --Werror -I crates \
    crates/rune_font/golden/golden_aat_morx_real_font/mojo.mojo \
    -o "$work_dir/mojo"
"$work_dir/mojo" "$@" > "$work_dir/mojo.txt"

if ! cmp -s "$work_dir/rust.txt" "$work_dir/mojo.txt"; then
    python3 - "$work_dir/rust.txt" "$work_dir/mojo.txt" <<'PY'
import pathlib, sys

for label, path in (("Rust", sys.argv[1]), ("Mojo", sys.argv[2])):
    print(f"{label} first output lines:")
    print("\n".join(pathlib.Path(path).read_text().splitlines()[:18]))
PY
    echo "Rust and Mojo real-font ShapePlan outputs differ." >&2
    exit 1
fi
printf 'Rust and Mojo ShapePlan outputs matched for %q (script %s, selector %s=%s, %s samples).\n' \
    "$1" "$2" "$3" "$4" "$(( $# - 4 ))"
if [[ "${SHOW_OUTPUTS:-0}" == "1" ]]; then
    cat "$work_dir/rust.txt"
fi
