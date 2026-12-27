#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$repo"
pixi run mojo build --target-accelerator=none --Werror \
    -I crates -I port \
    -Xlinker -framework -Xlinker CoreText \
    -Xlinker -framework -Xlinker CoreFoundation \
    -Xlinker -framework -Xlinker AppKit -Xlinker -lobjc \
    crates/rune_text_fonts/tests/test_sysfont_core_text_fallback.mojo -o "$tmp/test_sysfont_core_text_fallback"
"$tmp/test_sysfont_core_text_fallback"
