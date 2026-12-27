#!/bin/sh
set -eu

cd "$(dirname "$0")/../.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/rune-mac.XXXXXX")
trap 'rm -r "$tmp"' EXIT

xcrun clang -fobjc-arc -Wall -Wextra -Werror -O2 -c port/mac/window.m -o "$tmp/window.o"
pixi run mojo build --target-accelerator=none --Werror --fp-mode contract=off \
    -I crates -I port \
    -Xlinker "$tmp/window.o" -Xlinker -framework -Xlinker Cocoa \
    -Xlinker -framework -Xlinker QuartzCore -Xlinker -framework -Xlinker CoreGraphics \
    -o "$tmp/hello-window" port/mac/hello_window.mojo
"$tmp/hello-window" "$@"
