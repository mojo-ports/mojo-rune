# Local Noto real-font parity availability

Checked the installed font catalog with fontconfig on this Mac. Among the
real-font corpora in this step, `Noto Sans Myanmar` is available at
`/System/Library/Fonts/NotoSansMyanmar.ttc`. Noto Sans Arabic, Hebrew,
Bengali, Khmer, Tibetan, and Devanagari are not installed; those corpus
directories document their local fallback faces and leave each Noto-font gate
open.

The Myanmar Noto corpus is `golden_myanmar_real_font`, script `mymr`, with
2,000 strings and exact Rust/Mojo glyph, cluster, advance, and offset-bit
comparison.
