# Hebrew real-font parity corpus

`hebrew_2k.txt` contains 2,000 deterministic strings, 400 each of plain text,
niqqud vowels, dots/dagesh/raphe, cantillation, and mixed digits/punctuation.
`categories_2k.txt` records the category per row. `gen_corpus.py` regenerates
both files.

Noto Sans Hebrew is unavailable on this Mac. The real-font run uses installed
`/System/Library/Fonts/Supplemental/NewPeninimMT.ttc`, face 0. The harness uses
RTL direction with the `hebr` script tag and compares glyph IDs, clusters, and
exact position bits between Rust and Mojo.

The current first mismatch is sample 400 in `niqqud_vowels`, `בְּרֵאשִׁית`.
The initial letters agree, then the Rust result has 11 glyphs while Mojo has
10. Rust's first differing tail includes `126,14,...` and `177,14,...`, while
Mojo has `177,16,...` and glyph `20,14,...`; following mark/base slots also
have different clusters and glyph IDs. This is a niqqud mark ordering and
attachment mismatch. The standalone Hebrew mark-reordering helper is not
called from the production shaper, so this corpus records the result without
changing `shaper.mojo`.
