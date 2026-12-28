# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for the
AAC IMDCT (`Imdct.build`, `Imdct.transform`), part 153.2.

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/aac_imdct/rust/Cargo.toml > <scratch>/imdct_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/aac_imdct/aac_imdct_golden.mojo > <scratch>/imdct_mojo.txt
  diff <scratch>/imdct_rust.txt <scratch>/imdct_mojo.txt

Output values are the f32 bit patterns in decimal (Rust `f32::to_bits`).
Not covered: the Rust wrong-length no-op (`transform` returns early when the spectrum or output length
is wrong); the Mojo `transform` has no length guard, so that case is not in this golden.
"""

from std.memory import bitcast

from rune_audio.aac.imdct import Imdct


def main() raises:
    var out = String()
    for n in [16, 64, 256, 2048]:
        var plan = Imdct.build(n)
        out += "build " + String(n) + " ok\n"
        var n2 = n // 2
        var spec = List[Float32]()
        for i in range(n2):
            spec.append(Float32((i * 37) % 101) / Float32(101.0) - Float32(0.5))
        var scale = 1.0 / Float64(n)
        var res = List[Float32]()
        for _ in range(n):
            res.append(0.0)
        plan.transform(spec, res, scale)
        for i in range(n):
            out += "n" + String(n) + " " + String(i) + " " + String(UInt32(bitcast[DType.uint32](res[i]))) + "\n"

        var spec2 = List[Float32]()
        for i in range(n2):
            if i % 3 == 0:
                spec2.append(Float32(1.0))
            else:
                spec2.append(Float32(-0.25))
        var res2 = List[Float32]()
        for _ in range(n):
            res2.append(0.0)
        plan.transform(spec2, res2, 1.0)
        for i in range(n):
            out += "m" + String(n) + " " + String(i) + " " + String(UInt32(bitcast[DType.uint32](res2[i]))) + "\n"

    try:
        _ = Imdct.build(8192)
        out += "build 8192 ok\n"
    except e:
        out += "build 8192 err " + String(e) + "\n"
    try:
        _ = Imdct.build(12)
        out += "build 12 ok\n"
    except e:
        out += "build 12 err " + String(e) + "\n"
    print(out, end="")
