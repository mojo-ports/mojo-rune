#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export MODULAR_TELEMETRY_ENABLED=0
export MODULAR_CACHE_DIR=${MODULAR_CACHE_DIR:-"$tmp/mojo-cache"}
mojo_bin=${MOJO_BIN:-}
if [ -z "$mojo_bin" ] && [ -x "$repo/.pixi/envs/default/bin/mojo" ]; then
    mojo_bin="$repo/.pixi/envs/default/bin/mojo"
fi
if [ -z "$mojo_bin" ]; then
    echo "set MOJO_BIN or install the project Pixi environment" >&2
    exit 1
fi
# Copy the upstream module so the probe can reach admit_icon_svg through the full validate path.
mkdir "$tmp/svg_sanitize"
cp "$repo"/upstream/src/crates/rune-core/src/svg_sanitize/*.rs "$tmp/svg_sanitize/"
cp -R "$repo/upstream/src/crates/rune-core/src/svg_sanitize/validate" "$tmp/svg_sanitize/validate"
cp "$repo/crates/rune_core/golden/svg_sanitize_validate/probe.rs" "$tmp/svg_sanitize/golden_probe.rs"
printf '\npub mod golden_probe;\n' >> "$tmp/svg_sanitize/mod.rs"
cp "$repo/crates/rune_core/golden/svg_sanitize_validate/main.rs" "$tmp/main.rs"
rustc --edition=2024 -D warnings "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
"$mojo_bin" run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_core/golden/svg_sanitize_validate/svg_sanitize_validate_golden.mojo > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
