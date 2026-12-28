#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
golden="$repo_root/crates/rune_font/golden/golden_thai_lao_real_font"
harness="$repo_root/crates/rune_font/golden/golden_aat_kerx_f4_real_font/run.sh"

"$harness" /System/Library/Fonts/Supplemental/Thonburi.ttc thai "@$golden/thai_1k.txt"
"$harness" "/System/Library/Fonts/Supplemental/Lao Sangam MN.ttf" "lao " "@$golden/lao_1k.txt"
printf 'Exact gid, cluster, advance, and offset bits matched for 1000 Thai and 1000 Lao strings.\n'
