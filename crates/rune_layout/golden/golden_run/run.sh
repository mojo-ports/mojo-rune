#!/bin/sh
# usage: run.sh scenes.txt [workdir]  -> Rust golden vs Mojo golden for one scene file (exact f32 bits).
# Use `fuzz_all.sh` for the whole suite.  Files named cl*.txt (cull scenes) use the cull drivers.
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../.." && pwd)
F=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
W=${2:-${TMPDIR:-/tmp}/rune_layout_golden}
mkdir -p "$W"
"$HERE/build.sh" "$W" || exit 2
N=$(basename "$F")
case $N in cl*.txt) K=cull;; *) K=flex;; esac
if [ $K = cull ]; then RS=$W/rscull/target/release/lgolden_cull; MJ=$W/golden_cull; else RS=$W/rs/target/release/lgolden; MJ=$W/golden; fi
"$RS" "$F" > "$W/g_$N.out" 2> "$W/g_$N.err"
"$MJ" "$F" > "$W/m_$N.out" 2> "$W/m_$N.err"
head -3 "$W/m_$N.err"
python3 -I "$HERE/cmp.py" "$W/g_$N.out" "$W/m_$N.out"
