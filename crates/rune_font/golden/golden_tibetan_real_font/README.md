# Tibetan real-font parity corpus

`tibetan_2k.txt` contains 2,000 deterministic strings, 400 each of basic
letters, vowels, subjoined stacks, marks/syllables, and spaces/punctuation/
digits. `categories_2k.txt` records the category per row. `gen_corpus.py`
regenerates both files.

Noto Sans Tibetan is unavailable on this Mac. The local run uses the installed
`/System/Library/Fonts/Supplemental/Kailasa.ttc`, face 0, with script tag
`tibt`; the requested Noto font gate remains open. Rust and Mojo output is
compared by glyph ID, cluster, and exact bit patterns for advances and offsets.
