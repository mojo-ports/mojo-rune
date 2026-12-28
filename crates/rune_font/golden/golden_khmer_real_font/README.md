# Khmer real-font parity corpus

`khmer_2k.txt` contains 2,000 deterministic strings, 400 each of basic
letters, vowels, coeng stacks, marks/registers, and punctuation/digits.
`categories_2k.txt` records the category per row. `gen_corpus.py` regenerates
both files.

Noto Sans Khmer is unavailable on this Mac. The local run uses installed
`/System/Library/Fonts/Supplemental/Khmer MN.ttc`, face 0, with script tag
`khmr`. Rust/Mojo results are compared by glyph ID, cluster, and exact bit
patterns of advances and offsets.
