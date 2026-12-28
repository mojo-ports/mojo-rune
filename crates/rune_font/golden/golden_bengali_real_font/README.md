# Bengali real-font parity corpus

`bengali_2k.txt` contains 2,000 deterministic strings, 400 each of basic
letters, matras, virama conjuncts, marks/nukta, and words/digits/punctuation.
`categories_2k.txt` records the category per row. `gen_corpus.py` regenerates
both files.

Noto Sans Bengali is unavailable on this Mac. The local run uses installed
`/System/Library/Fonts/Supplemental/Bangla MN.ttc`, face 0, with script tag
`beng`. The runner compares Rust/Mojo glyph IDs, clusters, and exact position
bits.
