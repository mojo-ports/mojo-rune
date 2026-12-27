#!/bin/sh
# usage: build.sh workdir -> builds the Rust drivers (rs, rscull) and the Mojo drivers (golden, golden_cull) once.
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../.." && pwd)
W=$1
mk() { # name package main
  mkdir -p "$W/$1/src"
  printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2021"\n[dependencies]\nrune-layout = { path = "%s/upstream/src/crates/rune-layout" }\n[workspace]\n' "$2" "$ROOT" > "$W/$1/Cargo.toml"
  cp "$HERE/$3" "$W/$1/src/main.rs"
  (cd "$W/$1" && cargo build --release -q 2>/dev/null) || { echo "cargo build $1 failed"; exit 1; }
}
mk rs lgolden driver_main.rs || exit 1
mk rscull lgolden_cull cull_driver_main.rs || exit 1
cd "$ROOT" || exit 1
for m in golden golden_cull; do
  if [ ! -x "$W/$m" ] || [ "crates/rune_layout/golden/$m.mojo" -nt "$W/$m" ] || [ -n "$(find crates/rune_layout -name '*.mojo' -newer "$W/$m" 2>/dev/null)" ]; then
    pixi run mojo build --Werror --fp-mode contract=off -I crates -I port "crates/rune_layout/golden/$m.mojo" -o "$W/$m" || exit 1
  fi
done
