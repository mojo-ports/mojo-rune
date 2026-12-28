# Apple Chancery `morx` real-font fixture

The durable corpus uses `/System/Library/Fonts/Supplemental/Apple Chancery.ttf`
(face 0), script `latn`, and ligature-heavy Latin text. The font contains one
`morx` chain with 40 feature records and 25 subtables spanning types 1, 2, and
4. Its `liga=0` setting maps to AAT ligature selector type 1, selector 3.

Run the default-feature baseline with:

```sh
crates/rune_font/golden/golden_aat_morx_real_font/run.sh \
  "/System/Library/Fonts/Supplemental/Apple Chancery.ttf" latn - 0 \
  @crates/rune_font/golden/golden_aat_morx_real_font/latin_morx.txt
```

Probe the explicit selector path with:

```sh
crates/rune_font/golden/golden_aat_morx_real_font/run.sh \
  "/System/Library/Fonts/Supplemental/Apple Chancery.ttf" latn liga 0 \
  @crates/rune_font/golden/golden_aat_morx_real_font/latin_morx.txt
```

The Rust run uses the feature setting in both modes. Mojo `ShapePlan` converts
global settings through the font's `feat` table and passes the resulting AAT
selectors to morx dispatch. The four selector runs below match the checked-in
Rust outputs exactly (80 strings total), including the temporary exclusive
`tnum` fixture.

## Selector corpus

`latin_morx.txt` is the 20-string corpus for four explicit selector cases:
`liga=0`, `dlig=1`, `swsh=1`, and `tnum=1`. The checked-in
`rust_<tag>_<value>.txt` files are exact upstream Rust `ShapePlan` output for
each setting. Apple Chancery has AAT `feat` records for `liga` and `dlig`; it
has no type-36 swash record, so `swsh=1` is deliberately a mapped no-op case.

The installed Apple Chancery `feat` table has no mutually-exclusive feature
flags, and the 379 font paths visible to Fontconfig had no such flags either.
For `tnum=1` only, the corpus runner patches AAT `feat` type 6's exclusive bit
in a temporary copy of the real font. Its `morx`, glyph data, and all other
tables remain those of Apple Chancery. This exercises selector exclusivity
against the real mixed-chain records without claiming the installed font had
that bit set.

Regenerate the Rust oracle files with:

```sh
UPDATE_RUST_GOLDEN=1 SKIP_MOJO_COMPARE=1 \
  crates/rune_font/golden/golden_aat_morx_real_font/run_selector_corpus.sh
```

Compare all four settings against the checked-in Rust output with:

```sh
crates/rune_font/golden/golden_aat_morx_real_font/run_selector_corpus.sh
```

The earlier pre-wiring probes showed `liga=0` and `dlig=1` mismatches; they now
match after selector dispatch was connected. Individual probes remain
available through `run.sh` with `latn liga 0`, `latn dlig 1`, `latn swsh 1`, or
`latn tnum 1`; the `tnum` command must receive the temporary font produced by
`patch_feat_exclusive.py`.
