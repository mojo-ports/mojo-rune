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

The Rust run uses the feature setting in both modes. Mojo `ShapePlan` stores
the global setting, but its current `shape_slots` call to
`aat_morx_apply_dispatch` passes no selectors. Therefore the `liga=0` run is
the tracked open gate: the caller must convert `global_features` through
`feat` exclusivity and pass the resulting selectors to dispatch. The fixture
must match both modes after that handoff is wired. This corpus does not claim
real-font parity for feature-selected dispatch yet.
