#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$repo"
pixi run mojo build --target-accelerator=none --Werror \
    -I text_sysfonts -I unicode -I core -I motion \
    -Xlinker -framework -Xlinker CoreText \
    -Xlinker -framework -Xlinker CoreFoundation \
    -Xlinker -framework -Xlinker AppKit -Xlinker -lobjc \
    text_sysfonts/test_sysfont_core_text_fallback.mojo -o "$tmp/test_sysfont_core_text_fallback"
"$tmp/test_sysfont_core_text_fallback"
