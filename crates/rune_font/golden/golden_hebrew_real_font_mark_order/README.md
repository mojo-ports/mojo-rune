# New Peninim Hebrew mark-order fixture

This focused fixture uses New Peninim face 0 and input `בְּ`: bet U+05D1,
sheva U+05B0, and dagesh U+05BC. The input UTF-8 clusters are 0, 2, and 4.
The upstream Hebrew pre-GSUB mark reordering moves dagesh before sheva and
merges the mark run to cluster 2. The expected preprocessed slots are:

```text
144,0
117,2
136,2
```

`run.sh` extracts the upstream Rust reorder implementation, derives glyph IDs
from the installed font's cmap, and compares both the Rust and Mojo helper
outputs to `expected.txt`. This fixture tests the standalone preprocessing
helper; the production ShapePlan path still needs to call it. The current
shared production tree may also fail to compile because of an unrelated
`IndicMatraCmap` constraint error in `indic_layout.mojo`.
