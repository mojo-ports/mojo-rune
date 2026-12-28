#![allow(dead_code, unused_imports)]
// Golden driver for step 72.4: compiles upstream mips/srgb.rs unmodified and prints the same text as
// golden/mips_srgb/golden_mips_srgb.mojo. `byte` is copied verbatim from upstream mips.rs (line 765).
// Floats are printed as raw bit patterns (`to_bits()`). Build with `--features icc` so that
// encode_linear_clamped is compiled, as it is in the Mojo port.

mod mips;

fn main() {
    mips::dump();
}
