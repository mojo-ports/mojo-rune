#!/bin/sh
# usage: run.sh scenes.txt [ncols] -> compares golden vs mojo
S=scratch/layout
cd $S
cargo run --release -q -- $1 > $S/g_$1.out 2>/dev/null
cd .
uv run mojo run --Werror --fp-mode contract=off -I layout layout/golden.mojo $S/$1 > $S/m_$1.out 2> $S/m_$1.err
head -30 $S/m_$1.err
python3 -I $S/cmp.py $S/g_$1.out $S/m_$1.out $2
