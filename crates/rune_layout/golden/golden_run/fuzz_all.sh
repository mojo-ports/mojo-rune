#!/bin/sh
# usage: fuzz_all.sh SETDIR [workdir]
# Runs every scene file in SETDIR (*.txt whose first scene line starts with `scene`) plus freshly generated
# extreme-value sets (1e10..3e38, negatives, inf) through Rust and Mojo and compares exact f32 bits.
# Exit status 1 when any scene mismatches.  Set EXTREME_N (default 2500) to change the size of each extreme set.
HERE=$(cd "$(dirname "$0")" && pwd)
SET=$(cd "$1" && pwd)
W=${2:-${TMPDIR:-/tmp}/rune_layout_golden}
N=${EXTREME_N:-2500}
mkdir -p "$W/sets"
"$HERE/build.sh" "$W" || exit 2
for s in 1 2 3 4; do
  for m in flex mix; do
    python3 -I "$HERE/gen_extreme.py" $s $N $m 1e10,1e15,1e20,1e25,1e30,3e38 > "$W/sets/ex_${m}${s}.txt"
  done
done
python3 -I "$HERE/gen_extreme.py" 5 $N grid 1e10,1e20,1e30 > "$W/sets/ex_grid5.txt"
rm -f "$W"/r_*.txt
rc=0
for f in "$SET"/*.txt "$W"/sets/ex_*.txt; do
  n=$(basename "$f")
  grep -q '^scene ' "$f" || continue
  case $n in cl*.txt) RS=$W/rscull/target/release/lgolden_cull; MJ=$W/golden_cull;; *) RS=$W/rs/target/release/lgolden; MJ=$W/golden;; esac
  "$RS" "$f" > "$W/g_$n.out" 2>/dev/null
  "$MJ" "$f" > "$W/m_$n.out" 2>/dev/null
  echo "$n $(python3 -I "$HERE/cmp.py" "$W/g_$n.out" "$W/m_$n.out" | head -1)" > "$W/r_$n.txt"
done
cat "$W"/r_*.txt
# Totals.  nan-sign-only is an expected class, not a mismatch: both sides are NaN with the same payload and only
# the sign bit differs (IEEE 754 leaves it unspecified; upstream canonicalises NaN in cache keys and checks
# is_finite before any is_sign_* read, so a NaN sign never changes a layout result).
awk '{s+=$3; e+=$5; n+=$7; t+=substr($9,1,length($9)-1); b+=$11}
     END {print "total scenes", s, "exact", e, "nan-sign-only (expected)", n, "(tokens " t ")", "bad", b}' "$W"/r_*.txt
bad=$(cat "$W"/r_*.txt | grep -vc ' bad 0$')
echo "files with mismatches: $bad"
[ "$bad" = 0 ] || rc=1
exit $rc
