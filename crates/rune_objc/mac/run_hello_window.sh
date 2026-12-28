#!/bin/sh
# Build and run step 31's Hello window on the rune_objc bindings (no Objective-C shim).
set -eu

cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/rune-objc-mac.XXXXXX")
trap 'rm -r "$tmp"' EXIT

pixi run mojo build --target-accelerator=none --Werror --fp-mode contract=off \
    -I crates -I port -Xlinker -lobjc \
    -Xlinker -framework -Xlinker Cocoa \
    -Xlinker -framework -Xlinker QuartzCore -Xlinker -framework -Xlinker CoreGraphics \
    -o "$tmp/hello-window-objc" crates/rune_objc/mac/hello_window.mojo
"$tmp/hello-window-objc" "$@"
