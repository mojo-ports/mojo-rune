# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-psychoscript/src/absent.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: same 20000 deterministic operations and output lines as the scratch Rust driver
(which includes upstream absent.rs by path). Diff the two outputs."""
from rune_psychoscript.absent import AbsentCache


struct Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        self.state = self.state * 6364136223846793005 + 1442695040888963407
        return self.state >> 33


def _b(v: Bool) -> String:
    if v:
        return "true"
    return "false"


def main():
    var ids: List[String] = ["s0", "s1", "s2", "s3", "s4", "s5"]
    var cache = AbsentCache()
    var rng = Rng(42)
    for step in range(20000):
        var op = rng.next() % 10
        var id = ids[Int(rng.next() % 6)]
        var hash = UInt64(rng.next() % 400)
        if op <= 6:
            var full = cache.record_absent(id, hash)
            print(
                String(step) + " absent " + id + " " + String(hash) + " full=" + _b(full)
                + " gen=" + String(cache.generation(id)) + " has=" + _b(cache.contains(id, hash))
            )
            if full:
                cache.clear()
                print(String(step) + " clear")
        elif op <= 8:
            cache.record_present(id, hash)
            print(
                String(step) + " present " + id + " " + String(hash) + " gen="
                + String(cache.generation(id)) + " has=" + _b(cache.contains(id, hash))
            )
        else:
            print(
                String(step) + " query " + id + " " + String(hash) + " gen="
                + String(cache.generation(id)) + " has=" + _b(cache.contains(id, hash))
            )
