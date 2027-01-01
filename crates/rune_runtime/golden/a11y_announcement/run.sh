#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
sed '1s|^//!|//|' "$root/upstream/src/crates/rune-runtime/src/a11y/announcement.rs" > "$work_dir/announcement.rs"
(cd "$here" && RA_SRC="$work_dir/announcement.rs" CARGO_TARGET_DIR="$work_dir/target" cargo run --release --offline -q) > "$work_dir/rust.txt"
(cd "$root" && pixi run mojo run --Werror --fp-mode contract=off -I crates "$here/golden.mojo") > "$work_dir/mojo.txt"
diff "$work_dir/rust.txt" "$work_dir/mojo.txt" > "$work_dir/diff.txt" || true
echo "rust lines: $(wc -l < "$work_dir/rust.txt")  mojo lines: $(wc -l < "$work_dir/mojo.txt")  diff lines: $(wc -l < "$work_dir/diff.txt")"
head -40 "$work_dir/diff.txt"
