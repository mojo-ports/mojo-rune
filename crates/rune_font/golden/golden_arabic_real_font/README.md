# Arabic real-font parity corpus

`arabic_2k.txt` contains 2,000 deterministic strings, 400 each of plain text,
harakat, hamza/joining forms, shadda/sukun, and mixed digits/punctuation/
controls. `categories_2k.txt` records each row's category. `gen_corpus.py`
regenerates both files.

Noto Sans Arabic is unavailable on this Mac. The run uses installed
`/System/Library/Fonts/GeezaPro.ttc`, face 0. The Rust and Mojo ShapePlans use
RTL direction and script tag `arab`; output comparison includes glyph IDs,
clusters, and exact advance/offset bits.

The Rust oracle enables the upstream `aat` feature. With that configuration,
`طريق` (sample 0) matches exactly: both engines return glyphs `335, 363, 273,
293` with matching clusters and position bits. The earlier apparent type-1
mismatch came from this golden's Rust dependency omitting `aat`, which meant
Rust skipped `morx` entirely. `run_feature_diagnosis.sh` now reports parity for
all nine isolated subtables, including type 1 subtable 2 (coverage
`0x40000001`, feature flag `0x4`).

The full corpus now matches exactly across all 2,000 strings. The former
sample 1608 difference reduced to U+200F RIGHT-TO-LEFT MARK by itself. Geeza
Pro's active type-4 morx subtable has a format-0 lookup mapping glyph 0 to
glyph 0. Rust marks a glyph substituted whenever a lookup entry exists,
including an identity mapping. Mojo previously marked substitution only when
the gid changed, then hid the unmarked default-ignorable and emitted space
glyph 3. The type-4 path now preserves lookup presence, matching Rust and
keeping the RLM as gid 0 with its original advance. A focused ShapePlan test
covers that identity mapping.

`run_feature_diagnosis.sh` probes the subtable path on this font. Its cmap
results match for the four input codepoints. Turning off each of `isol`, `fina`,
`medi`, `init`, `rlig`, `rclt`, `calt`, `liga`, `clig`, `mark`, and `mkmk`
individually leaves both engines' outputs unchanged. The AAT `morx` table has
one chain and nine subtables. Reproducing each chain with only one subtable
yields Rust/Mojo parity for all nine. This isolates the corrected behavior to
type-4 substitution-presence tracking rather than Arabic type-1 state
execution.
