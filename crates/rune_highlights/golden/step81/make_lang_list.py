#!/usr/bin/env python3
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights (golden corpus for step 81)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Writes the per-language golden list: one `<lang>\\t<path>` line per (file, language) run.

The 500 upstream files of the AUTO corpus (corpus/list.txt, lines 1..500, seed 81) are each lexed in one of
20 languages by rotation (file i gets LANGS[i % 20], so 25 files per language). The 174 synthetic edge-case
files in corpus/synth are lexed in every one of the 20 languages.
"""

import os
import sys

S = "scratch/step81/corpus"
LANGS = [
    "rust", "python", "javascript", "typescript", "go", "c", "cpp", "java", "kotlin", "swift",
    "ruby", "bash", "json", "yaml", "toml", "markdown", "css", "html", "lua", "sql",
]


def main():
    paths = [l for l in open(os.path.join(S, "list.txt")).read().split("\n") if l]
    upstream = [p for p in paths if not p.startswith(os.path.join(S, "synth"))][:500]
    synth = sorted(p for p in paths if p.startswith(os.path.join(S, "synth")))
    assert len(upstream) == 500 and len(synth) == 174, (len(upstream), len(synth))
    rows = []
    for i, p in enumerate(upstream):
        rows.append((LANGS[i % len(LANGS)], p))
    for p in synth:
        for lang in LANGS:
            rows.append((lang, p))
    out = os.path.join(S, "lang_list.txt")
    with open(out, "w") as f:
        for lang, p in rows:
            f.write(f"{lang}\t{p}\n")
    print(len(rows), "rows;", len(upstream), "upstream files over", len(LANGS), "languages;", out, file=sys.stderr)


if __name__ == "__main__":
    main()
