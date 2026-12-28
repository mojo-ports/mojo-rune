#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib,struct,sys
def feat(flags,version=0x10000,truncate=False):
    records=b''.join(struct.pack('>HHIHH',ft,0,0,flag,0) for ft,flag in sorted(flags.items()))
    raw=struct.pack('>IHHI',version,len(flags),0,0)+records
    return raw[:-1] if truncate else raw
cases=[
 ('-','liga=1,liga=0,tnum=1,zzzz=1,ss01=1,ss20=0,ss21=1'),
 (feat({1:0x8000,6:0}),'liga=1,tnum=1,pnum=0'),
 (feat({6:0x8000,37:0}),'tnum=1,pnum=1,smcp=1,c2sc=1'),
 (feat({1:0,6:0x8000,35:0x8000}),'liga=1,tnum=1,ss01=1'),
 (feat({6:0x8000},version=0x20000),'tnum=1,pnum=1'),
 (feat({1:0x8000},truncate=True),'liga=1,tnum=1'),
 ('-','calt=4,frac=2,swsh=0,ss20=7,SS01=1'),
 (feat({20:0x8000,22:0}),'trad=1,smpl=0,pwid=1,fwid=1'),
]
pathlib.Path(sys.argv[1],'cases.txt').write_text(''.join((('-' if f=='-' else f.hex())+'|'+s+'\n') for f,s in cases))
PY
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_feature_settings/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_feature_settings/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s FeatureSetting-to-AAT selector cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
