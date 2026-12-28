# Apple Chancery ranged `morx` execution

This fixture compares Rust and Mojo shaping for `office office` with `liga=0`
restricted to clusters `0..4`. It exercises per-cluster feature selection and
execution across the cut between the first and second word. The exact Rust
output is stored in `apple_chancery_ranged_liga.expected.txt`.

Run with:

```sh
crates/rune_font/golden/golden_aat_morx_ranged_real_font/run.sh
```
