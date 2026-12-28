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

## Hangul corpus

`hangul_2k.txt` contains 1,000 deterministic precomposed syllable strings,
followed by 1,000 strings decomposed to modern L/V/T Jamo. Regenerate it with
`python3 gen_hangul_corpus.py`, then run:

```sh
crates/rune_font/golden/golden_aat_kerx_f4_real_font/run.sh \
  /System/Library/Fonts/AppleSDGothicNeo.ttc hang \
  @crates/rune_font/golden/golden_aat_kerx_f4_real_font/hangul_2k.txt
```

On this host, the first 1,000 precomposed strings match exactly. The first
mismatch is decomposed string 1,000 (`벘`): Rust composes it to glyph 12641 at
cluster 0, while Mojo emits three Jamo glyphs 18289, 18307, 18343 at clusters
0, 3, 6. All emitted advances are `1146634240` and offsets are zero. This is a
Hangul preprocessing/production integration gap, not a kerx position delta.
The standalone Hangul preprocessing helpers exist, but the current real-font
ShapePlan path does not call them. The active `shaper.mojo` edit belongs to
another worker, so this parity slice records the failure without changing that
file.
