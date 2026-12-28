#!/bin/sh
# Golden check: Rust dumper output vs Mojo driver output (expect an empty diff).
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../.." && pwd)
out=${TMPDIR:-/tmp}/rune_dbus_golden_mojo.txt
(cd "$root" && pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_dbus/golden/codec/codec_golden.mojo) > "$out"
diff "$here/expected_rust.txt" "$out" && echo "codec golden: empty diff ($(wc -l < "$out" | tr -d ' ') lines)"
