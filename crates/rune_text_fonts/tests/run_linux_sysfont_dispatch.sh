#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../.." && pwd)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$repo_root"
cc -shared -fPIC -O2 -o "$work_dir/librune_text_fonts_sysfont.so" \
    crates/rune_text_fonts/fontconfig_bridge.c \
    crates/rune_text_fonts/fontconfig_sort_bridge.c \
    crates/rune_text_fonts/fontconfig_script_bridge.c \
    crates/rune_text_fonts/sysfont_file_bridge.c \
    -ldl

pixi run mojo build --target-accelerator=none --Werror -I crates \
    -o "$work_dir/test_sysfont_linux_dispatch" \
    -Xlinker "$work_dir/librune_text_fonts_sysfont.so" \
    crates/rune_text_fonts/tests/test_sysfont_linux_dispatch.mojo
"$work_dir/test_sysfont_linux_dispatch"
