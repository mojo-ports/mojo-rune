# Apple Chancery ranged `morx` execution

This fixture compares Rust and Mojo shaping for `office office` with seven
ranged feature configurations. It covers either word independently, a range
cut through the `ffi` sequence, `dlig`, the feat-exclusive `tnum` selector,
overlapping ranges for one tag, and overlapping `liga`/`dlig` ranges. Apple
Chancery has one `morx` chain with 40 feature records and 25 subtables spanning
types 1, 2, and 4. The exact Rust output for the original `liga=0`, clusters
`0..4` case remains stored in `apple_chancery_ranged_liga.expected.txt`.

Run with:

```sh
crates/rune_font/golden/golden_aat_morx_ranged_real_font/run.sh
```

The runner compares every case with upstream Rust and also checks the first
case against the saved Rust output.
