# Ported from Rune (https://github.com/anomalyco/rune), crates/procwatch/src/alloc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: same 2000 deterministic ThreadTraffic triples as the scratch Rust printer."""
from procwatch.alloc.mod import ThreadTraffic


struct Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        self.state = self.state * 6364136223846793005 + 1442695040888963407
        return self.state >> 33


def pick(r: UInt64) -> UInt64:
    var k = r & 7
    if k == 0:
        return 0
    if k == 1:
        return 1
    if k == 2:
        return 0x7FFF_FFFF_FFFF_FFFF
    if k == 3:
        return 0x8000_0000_0000_0000
    if k == 4:
        return 0xFFFF_FFFF_FFFF_FFFF
    if k == 5:
        return r >> 1
    return r


def main():
    var rng = Rng(0x9E3779B97F4A7C15)
    for i in range(2000):
        var t = ThreadTraffic(pick(rng.next()), pick(rng.next()), pick(rng.next()))
        var s = ThreadTraffic(pick(rng.next()), pick(rng.next()), pick(rng.next()))
        var d = t.delta_since(s)
        var sat = t.saturating_add(s)
        print(
            String(i), " net=", String(t.net_bytes()), " alloc=", String(t.alloc_bytes()),
            " delta=", String(d.requests), ",", String(d.bytes), ",", String(d.dealloc_bytes),
            " sat=", String(sat.requests), ",", String(sat.bytes), ",", String(sat.dealloc_bytes),
        )
