# Arabic real-font parity corpus

`arabic_2k.txt` contains 2,000 deterministic strings, 400 each of plain text,
harakat, hamza/joining forms, shadda/sukun, and mixed digits/punctuation/
controls. `categories_2k.txt` records each row's category. `gen_corpus.py`
regenerates both files.

Noto Sans Arabic is unavailable on this Mac. The run uses installed
`/System/Library/Fonts/GeezaPro.ttc`, face 0. The Rust and Mojo ShapePlans use
RTL direction and script tag `arab`; output comparison includes glyph IDs,
clusters, and exact advance/offset bits.

The first mismatch is sample 0 in the `plain` category, `طريق`. Clusters are
the same (`6, 4, 2, 0`), but every glyph ID differs: Rust `332, 362, 272,
292`; Mojo `335, 363, 273, 293`. One advance also differs at cluster 4
(`1152458752` Rust, `1143209984` Mojo); offsets are zero. This is an Arabic
contextual-form lookup mismatch, before harakat or punctuation cases. The
production Arabic joining/preprocessing path is not wired through ShapePlan,
so this corpus records the baseline without changing `shaper.mojo`.
