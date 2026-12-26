#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
# Several ports use the same bare module names. Namespace the conflicting
# imports in temporary copies while preserving the standalone ports.
modules=$(mktemp -d "${TMPDIR:-/tmp}/rune-mac.XXXXXX")
trap 'rm -r "$modules"' EXIT
for file in paint/*.mojo raster/*.mojo; do
    name=${file##*/}
    if [ "$file" = "paint/types.mojo" ]; then
        name=paint_types.mojo
    fi
    sed 's/^from types import /from paint_types import /' "$file" > "$modules/$name"
done
mkdir "$modules/font" "$modules/unicode"
for file in font/*.mojo; do
    name=${file##*/}
    if [ "$name" = "value.mojo" ]; then
        name=font_value.mojo
    fi
    sed 's/^from value import /from font_value import /' "$file" > "$modules/font/$name"
done
for file in unicode/*.mojo; do
    name=${file##*/}
    if [ "$name" = "props.mojo" ]; then
        name=unicode_props.mojo
    fi
    sed 's/^from props import /from unicode_props import /' "$file" > "$modules/unicode/$name"
done

xcrun clang -fobjc-arc -Wall -Wextra -Werror -O2 -c mac/window.m -o "$modules/window.o"
pixi run mojo build --target-accelerator=none --Werror --fp-mode contract=off \
    -I app -I el -I layout -I "$modules" -I core -I motion -I justify \
    -I textlay -I "$modules/font" -I "$modules/unicode" -I text_raster \
    -Xlinker "$modules/window.o" -Xlinker -framework -Xlinker Cocoa \
    -Xlinker -framework -Xlinker QuartzCore -Xlinker -framework -Xlinker CoreGraphics \
    -o "$modules/hello-window" mac/hello_window.mojo
"$modules/hello-window" "$@"
