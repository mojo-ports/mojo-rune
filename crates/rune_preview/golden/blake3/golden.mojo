# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/blake3.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver: same LCG inputs and output format as blake3_ref.rs (Rust side compiles upstream blake3.rs).
from rune_preview.blake3 import Hasher, hash_hex


struct Lcg(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        self.state = self.state * 6364136223846793005 + 1442695040888963407
        return self.state >> 33


def gen(mut rng: Lcg, n: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        out.append(UInt8(rng.next() & 0xFF))
    return out^


def main() raises:
    var rng = Lcg(0x5EED_B1A3_0143_0001)
    var lens = List[Int]()
    for n in range(2201):
        lens.append(n)
    for n in [4095, 4096, 4097, 8192, 65536, 65537, 1 << 20, (1 << 20) + 3]:
        lens.append(n)
    for n in lens:
        var data = gen(rng, n)
        print("one", n, hash_hex(Span(data)))
    var splits = [1, 7, 63, 64, 65, 1000, 1023, 1024, 1025]
    for n in [0, 1, 64, 65, 1024, 1025, 2048, 3000, 5000, 70000]:
        var data = gen(rng, n)
        for s in splits:
            var h = Hasher()
            var pos = 0
            while pos < n:
                var take = min(s, n - pos)
                h.update(Span(data)[pos : pos + take])
                pos += take
            print("inc", n, s, h.finalize_hex())
