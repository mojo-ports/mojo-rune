#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 3 ]]; then
    echo "usage: $0 FONT_PATH SCRIPT_TAG TEXT [TEXT ...]" >&2
    exit 2
fi

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$repo_root"
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
    --manifest-path crates/rune_font/golden/golden_aat_kerx_f4_real_font/Cargo.toml \
    -- "$@" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none --Werror -I crates \
    crates/rune_font/golden/golden_aat_kerx_f4_real_font/mojo.mojo \
    -o "$work_dir/mojo"
"$work_dir/mojo" "$@" > "$work_dir/mojo.txt"

if ! cmp -s "$work_dir/rust.txt" "$work_dir/mojo.txt"; then
    python3 - "$work_dir/rust.txt" "$work_dir/mojo.txt" <<'PY'
import pathlib, sys

def cases(path):
    result = []
    current = None
    for line in pathlib.Path(path).read_text().splitlines():
        if line.startswith("text="):
            if current is not None:
                result.append(current)
            current = [line, []]
        elif current is not None:
            current[1].append(line)
    if current is not None:
        result.append(current)
    return result

rust = cases(sys.argv[1])
mojo = cases(sys.argv[2])
for i in range(max(len(rust), len(mojo))):
    r = rust[i] if i < len(rust) else ["<missing Rust case>", []]
    m = mojo[i] if i < len(mojo) else ["<missing Mojo case>", []]
    if r != m:
        print(f"first differing sample: {i}")
        print(r[0])
        print("Rust:")
        print("\n".join(r[1]))
        print("Mojo:")
        print("\n".join(m[1]))
        break
PY
    exit 1
fi
printf 'Rust and Mojo ShapePlan outputs matched for %q (face 0, script %s, %s samples).\n' "$1" "$2" "$(( $# - 2 ))"
if [[ "${SHOW_OUTPUTS:-0}" == "1" ]]; then
    cat "$work_dir/rust.txt"
fi
