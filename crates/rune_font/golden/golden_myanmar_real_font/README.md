# Myanmar real-font parity corpus

`myanmar_2k.txt` contains 2,000 deterministic strings, 400 each of basic
letters, vowels/tones, medials, stacks/kinzi, and controls/mixed text.
`categories_2k.txt` records the corresponding category. `gen_corpus.py`
regenerates both files.

The run uses the installed `/System/Library/Fonts/NotoSansMyanmar.ttc`, face
0, with the `mymr` script tag. The Rust/Mojo runner compares glyph IDs,
clusters, and the exact bit patterns of advances and offsets.
