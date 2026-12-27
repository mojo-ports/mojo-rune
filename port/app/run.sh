#!/bin/sh
set -eu

cd "$(dirname "$0")/../.."
case ${1:-} in
    boxes|hello|border|text_sizes) demo=$1; shift ;;
    *) echo "Usage: port/app/run.sh boxes output.png | port/app/run.sh hello off|on output.png | port/app/run.sh border output.png | port/app/run.sh text_sizes output.png" >&2; exit 2 ;;
esac

pixi run mojo run --target-accelerator cpu --Werror --fp-mode contract=off \
    -I crates -I port "port/app/$demo.mojo" "$@"
