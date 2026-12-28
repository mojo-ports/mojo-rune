# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for the
MP3 synthesis stages (`reorder`, `antialias`, `hybrid_synthesis`, `polyphase_synthesis`), part 153.8.

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/mp3_synth/rust/Cargo.toml > <scratch>/mp3_synth_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off --target-accelerator=none -I crates -I port \
      crates/rune_audio/golden/mp3_synth/mp3_synth_golden.mojo > <scratch>/mp3_synth_mojo.txt
  diff <scratch>/mp3_synth_rust.txt <scratch>/mp3_synth_mojo.txt

Values are the f32 bit patterns in decimal (Rust `f32::to_bits`). Each case_id is one (sample rate,
block type, rzero) combination; the same integer input formula as the Rust driver.
Not covered: the Rust `Mp3Tables` statics are compile-time; the Mojo side bakes them in
`build_tables()` (same arithmetic, checked by the synth tests).
"""

from std.memory import bitcast

from rune_audio.mp3.header import FrameHeader
from rune_audio.mp3.synth import (
    antialias,
    build_tables,
    hybrid_synthesis,
    new_polyphase_state,
    polyphase_synthesis,
    reorder,
)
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


def line(tag: String, case_id: Int, step: Int, v: List[Float32]) -> String:
    var s = tag + " " + String(case_id) + " " + String(step) + ":"
    for i in range(len(v)):
        s += " " + String(UInt32(bitcast[DType.uint32](v[i])))
    return s


def main() raises:
    var tabs = build_tables()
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
                ch.block_type = kinds[ki]
                ch.rzero = rzeros[ri]
                var state = new_polyphase_state()
                var overlap = List[Float32]()
                for _ in range(576):
                    overlap.append(0.0)
                var seed0 = case_id * 7 + 1
                var buf = gen(576, seed0)
                reorder(header, ch, buf)
                out += line("reorder", case_id, 0, buf) + "\n"
                out += "rzero " + String(case_id) + " 0 " + String(ch.rzero) + "\n"
                antialias(tabs, ch, buf)
                out += line("antialias", case_id, 0, buf) + "\n"
                out += "rzero " + String(case_id) + " 1 " + String(ch.rzero) + "\n"
                for g in range(2):
                    var samples = buf.copy() if g == 0 else gen(576, seed0 + 100 + g)
                    hybrid_synthesis(tabs, ch, overlap, samples)
                    out += line("hybrid", case_id, g, samples) + "\n"
                    out += line("overlap", case_id, g, overlap) + "\n"
                    var pcm = List[Float32]()
                    for _ in range(576):
                        pcm.append(0.0)
                    polyphase_synthesis(tabs, state, samples, pcm)
                    out += line("pcm", case_id, g, pcm) + "\n"
                case_id += 1
    print(out, end="")
