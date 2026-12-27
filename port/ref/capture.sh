#!/bin/sh
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
out="$repo/port/ref"
cd "$repo/upstream/src"

RUNE_CPU_FIRST=only cargo run --offline -p hello -- \
    --snap "$out/hello-off.png" \
    --tree "$out/hello-off.txt" \
    --font-smoothing windfoil-chromium
RUNE_CPU_FIRST=only cargo run --offline -p hello -- \
    --snap "$out/hello-on.png" \
    --tree "$out/hello-on.txt" \
    --scene on \
    --font-smoothing windfoil-chromium
