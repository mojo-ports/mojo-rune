# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for the
ADTS header parser, sync scanner and frame iterator (`rune_audio.aac.adts`), part 153.4.

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/aac_adts/rust/Cargo.toml > <scratch>/aac_adts_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/aac_adts/aac_adts_golden.mojo > <scratch>/aac_adts_mojo.txt
  diff <scratch>/aac_adts_rust.txt <scratch>/aac_adts_mojo.txt

Errors print the Rust `AacError` Debug name (the Mojo side raises `Error(<name>)`).
"""

from rune_audio.aac.adts import (
    AdtsFrame,
    AdtsFrameIter,
    AdtsHeader,
    find_adts_sync,
)


struct Lcg(Copyable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def draw(mut self) -> Int:
        self.s = (self.s * 1103515245 + 12345) & 0x7FFFFFFF
        return self.s


def gen_input(mut rng: Lcg) -> List[UInt8]:
    """Same byte stream as `gen_input` in the Rust driver."""
    var big = rng.draw() % 4 == 0
    var length = rng.draw() % (400 if big else 40)
    var d = List[UInt8]()
    for _ in range(length):
        d.append(UInt8(rng.draw() % 256))
    var mode = rng.draw() % 4
    if mode >= 1 and length >= 7:
        var p = rng.draw() % (length - 6)
        if mode == 1:
            p = 0
        var r1 = rng.draw()
        var b1 = 0xF0 | (r1 & 0x0F)
        if (r1 >> 4) % 4 != 0:
            b1 = b1 & 0xF9
        var r2 = rng.draw()
        var sr = rng.draw() % 14
        var b2 = (r2 & 0xC3) | (sr << 2)
        d[p] = 0xFF
        d[p + 1] = UInt8(b1)
        d[p + 2] = UInt8(b2)
        d[p + 3] = 0
        d[p + 4] = UInt8(rng.draw() % 64)
        d[p + 5] = UInt8(rng.draw() % 256)
        d[p + 6] = UInt8(rng.draw() % 256)
    return d^


def b2i(b: Bool) -> Int:
    if b:
        return 1
    return 0


def main() raises:
    var out = String()
    var rng = Lcg(12345)
    for i in range(2000):
        var d = gen_input(rng)
        out += "in " + String(i) + " len " + String(len(d)) + "\n"
        try:
            var h = AdtsHeader.parse(d)
            var ch = h.channels()
            out += (
                "ok " + String(b2i(h.mpeg2)) + " " + String(b2i(h.has_crc)) + " "
                + String(h.object_type) + " " + String(h.sample_rate) + " "
                + String(h.channel_config) + " " + String(h.frame_len) + " "
                + String(h.header_len) + " " + String(h.buffer_fullness) + " "
                + String(h.raw_data_blocks) + " " + String(h.payload_len()) + " "
                + String(ch) + "\n"
            )
        except e:
            out += "err " + String(e) + "\n"
        out += "sync " + String(find_adts_sync(d)) + "\n"
        var it = AdtsFrameIter(d.copy())
        var n = 0
        var f = AdtsFrame(0, AdtsHeader(False, False, 0, 0, 0, 0, 0, 0, 0), List[UInt8]())
        while it.next_frame(f):
            var sum = 0
            for b in f.payload:
                sum += Int(b)
            out += (
                "frame " + String(f.offset) + " " + String(f.header.frame_len) + " "
                + String(f.header.header_len) + " " + String(len(f.payload)) + " "
                + String(sum) + "\n"
            )
            n += 1
        out += "frames " + String(n) + "\n"
    print(out, end="")
