# Devanagari real-font parity corpus

`devanagari_2k.txt` contains 2,000 deterministic strings, grouped into 400
each of basic letters, matra placement, virama conjuncts, nukta/marks, and
words/digits. `categories_2k.txt` gives the corresponding category per row.
`gen_corpus.py` regenerates both files.

The requested installed Noto Sans Devanagari face is unavailable on this Mac.
The current real-font run uses `/System/Library/Fonts/Kohinoor.ttc`, which is
installed and Devanagari-capable. This advances the local real-font parity
check; the Noto Sans Devanagari gate remains open.

Run `run_corpus.sh` from any directory to compare Rust and Mojo ShapePlan
outputs, including glyph IDs, clusters, and the exact bit patterns of all
positions. On the current tree, the first mismatch is sample 401 in the
matra-placement category (`रै कि`): Rust ends with `780,7,...` then
`51,7,...`; Mojo ends with `51,7,...` then `28,10,...`. The first word and
space match. This points to Indic pre-base matra ordering/processing in the
second word; the production dispatch wiring is owned elsewhere, so this corpus
records the mismatch without changing the shaper.
