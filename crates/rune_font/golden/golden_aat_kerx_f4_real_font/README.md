# Real-font kerx format-4 parity

`run.sh FONT_PATH SCRIPT_TAG TEXT [TEXT ...]` shapes face 0 of one installed font with
the Rust and Mojo `ShapePlan` APIs and diffs each output glyph's id, cluster,
and exact f32 advance/offset bits. The font stays outside the repository.

The Mac installation has confirmed kerx format-4 subtables in
`/System/Library/Fonts/Supplemental/Bangla MN.ttc` (`beng`),
`/System/Library/Fonts/Supplemental/Myanmar MN.ttc` (`mymr`), and
`/System/Library/Fonts/ArialHB.ttc` (face 0 has format 4). For example:

```sh
crates/rune_font/golden/golden_aat_kerx_f4_real_font/run.sh \
  "/System/Library/Fonts/Supplemental/Bangla MN.ttc" beng "কো"
```

This is a real-font ShapePlan comparison and leaves table precedence unchanged.
The listed fonts also contain `morx`, `GSUB`, and `GPOS`, so script-level
differences can arise outside kerx.

On this host, the Bangla MN `beng` sample `কু` matched exactly in both runners:

```text
133,0,1151746048,0,0,0
170,3,0,0,3284107264,0
```

The fields are glyph id, UTF-8 cluster, then the bit patterns for x advance,
y advance, x offset, and y offset. The second glyph has a nonzero x offset
(`-383.0` font units), exercising the real format-4 anchor path. The control
sample `কা` also matched, with a zero offset on its second glyph. The ArialHB
`arab` sample `سلام` matched as well.

The second corpus combines marked and unmarked Bengali clusters and includes
both zero and nonzero anchor deltas. Run it with:

```sh
crates/rune_font/golden/golden_aat_kerx_f4_real_font/run_bengali_corpus.sh
```

Pass a different font path as the first argument to check another installation.
The exact per-glyph output is recorded in `bengali_corpus.expected.txt`.
