#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
golden="$repo_root/crates/rune_font/golden/golden_arabic_real_font"
font="/System/Library/Fonts/GeezaPro.ttc"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$repo_root"
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
    --manifest-path "$golden/Cargo.toml" --bin arabic-real-font-golden -- \
    "$font" "$golden/arabic_2k.txt" \
    > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates "$golden/main.mojo" \
    -o "$work_dir/mojo"
"$work_dir/mojo" "$font" "$golden/arabic_2k.txt" > "$work_dir/mojo.txt"

if cmp -s "$work_dir/rust.txt" "$work_dir/mojo.txt"; then
    printf 'Exact gid, cluster, and position bits matched for 2000 Arabic strings using Geeza Pro.\n'
    exit 0
fi
python3 - "$work_dir/rust.txt" "$work_dir/mojo.txt" "$golden/categories_2k.txt" <<'PY'
import pathlib
import sys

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

rust, mojo = cases(sys.argv[1]), cases(sys.argv[2])
categories = pathlib.Path(sys.argv[3]).read_text().splitlines()
for index in range(max(len(rust), len(mojo))):
    r = rust[index] if index < len(rust) else ["<missing Rust case>", []]
    m = mojo[index] if index < len(mojo) else ["<missing Mojo case>", []]
    if r != m:
        category = categories[index] if index < len(categories) else "unknown"
        print(f"first differing sample: {index} ({category})")
        print(r[0])
        print("Rust:")
        print("\n".join(r[1]))
        print("Mojo:")
        print("\n".join(m[1]))
        break
PY
exit 1
