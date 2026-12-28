#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
font_path="${1:-/System/Library/Fonts/Supplemental/Bangla MN.ttc}"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

SHOW_OUTPUTS=1 "$script_dir/run.sh" "$font_path" beng \
    'ককাকু' 'কক কা কু' 'কাকু কক' > "$work_dir/parity.txt"
tail -n +2 "$work_dir/parity.txt" > "$work_dir/output.txt"
diff -u "$script_dir/bengali_corpus.expected.txt" "$work_dir/output.txt"
printf 'Three Bengali marked/unmarked real-font cases matched Rust and the recorded output.\n'
