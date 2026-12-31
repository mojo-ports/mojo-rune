#!/bin/sh
# Builds tests/test_thread.mojo once and runs the binary 50 times. Run from the repo root.
# Usage: crates/rune_thread/tests/run_thread_50.sh [extra mojo build flags, e.g. --sanitize thread]
set -u
bin="${TMPDIR:-/tmp}/rune_thread_test_bin"
pixi run mojo build --Werror --fp-mode contract=off "$@" -I crates -I port \
  crates/rune_thread/tests/test_thread.mojo -o "$bin" || exit 2
pass=0
for i in $(seq 1 50); do
  if "$bin" >/dev/null 2>&1; then pass=$((pass + 1)); else echo "run $i failed"; fi
done
echo "passed $pass of 50"
[ "$pass" -eq 50 ]
