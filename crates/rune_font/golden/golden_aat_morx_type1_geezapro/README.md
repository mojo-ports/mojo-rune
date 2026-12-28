# Geeza Pro morx type-1 oracle fixture

This local fixture extracts Geeza Pro's original `morx` subtable 2 (type 1,
coverage `0x40000001`, feature flag `0x4`) and wraps it in a one-subtable
featureless chain. The Rust golden runs upstream `ShapePlan` on the patched
font in RTL mode. The Mojo golden calls `aat_morx_apply_type1_table` directly
on the same isolated chain and same cmap glyphs for `طريق`.

The Rust oracle is built with the upstream `aat` feature enabled. It yields
gids `293,273,363,335` at clusters `0,2,4,6`, matching the direct Mojo type-1
executor. `tests/test_aat_morx_type1_geezapro.mojo` checks those four glyphs.
This is a real local-font fixture; Geeza Pro is required at
`/System/Library/Fonts/GeezaPro.ttc`.

Run the focused fixture and test with `run.sh`.
