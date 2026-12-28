# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for
`requantize` (global gain, subblock gain, scalefactor and pre-emphasis scaling), part 153.6.

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/mp3/rust/Cargo.toml > <scratch>/mp3_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off --target-accelerator=none -I crates -I port \
      crates/rune_audio/golden/mp3/mp3_golden.mojo > <scratch>/mp3_mojo.txt
  diff <scratch>/mp3_rust.txt <scratch>/mp3_mojo.txt

Values are the f32 bit patterns in decimal (Rust `f32::to_bits`).
"""

from std.memory import bitcast

from rune_audio.mp3.header import FrameHeader
from rune_audio.mp3.requant_stereo import requantize
from rune_audio.mp3.types import (
    BlockKind,
    ChannelKind,
    ChannelMode,
    GranuleChannel,
    MpegVersion,
    new_granule_channel,
)


def gen(n: Int, seed: Int) -> List[Float32]:
    """Deterministic input in [-1, 1): same integer formula as the Rust driver."""
    var out = List[Float32]()
    for i in range(n):
        var k = (i * 2654435761 + seed * 40503) % 1000
        out.append(Float32(k) / Float32(500.0) - Float32(1.0))
    return out^


def main() raises:
    var kinds = List[BlockKind]()
    kinds.append(BlockKind.Long)
    kinds.append(BlockKind.Start)
    kinds.append(BlockKind.Short)
    kinds.append(BlockKind.ShortMixed)
    kinds.append(BlockKind.End)
    var rzeros = List[Int]()
    rzeros.append(0)
    rzeros.append(100)
    rzeros.append(300)
    rzeros.append(576)
    var out = String()
    var case_id = 0
    for sr in range(9):
        for ki in range(len(kinds)):
            for ri in range(len(rzeros)):
                var header = FrameHeader(
                    MpegVersion.Mpeg1,
                    128000,
                    44100,
                    sr,
                    ChannelMode(ChannelKind.Stereo, False, False),
                    False,
                    417,
                )
                var ch = new_granule_channel()
                ch.global_gain = 120 + case_id % 60
                ch.block_type = kinds[ki]
                ch.subblock_gain[0] = case_id % 8
                ch.subblock_gain[1] = (case_id // 8) % 8
                ch.subblock_gain[2] = (case_id // 64) % 8
                ch.preflag = case_id % 2 == 1
                ch.scalefac_scale = case_id % 3 == 0
                for i in range(39):
                    ch.scalefacs[i] = (i * 5 + case_id) % 16
                ch.rzero = rzeros[ri]
                var buf = gen(576, case_id * 7 + 1)
                requantize(header, ch, buf)
                var line = "req " + String(case_id) + ":"
                for i in range(len(buf)):
                    line += " " + String(UInt32(bitcast[DType.uint32](buf[i])))
                out += line + "\n"
                case_id += 1
    print(out, end="")
