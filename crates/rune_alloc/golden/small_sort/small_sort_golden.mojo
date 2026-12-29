# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-alloc/src/sort.rs (small_sort_unstable_by)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden printer matching golden/small_sort/main.rs (same xorshift inputs, same output format)."""
from rune_alloc.alloc_sort import small_sort_unstable_by


@fieldwise_init
struct KI(Copyable, ImplicitlyCopyable):
    var key: UInt64
    var idx: UInt32


def lt_key(a: KI, b: KI) -> Bool:
    return a.key < b.key


def nx(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def main() raises:
    var r = UInt64(0x9E3779B97F4A7C15)
    var out = String()
    var moduli: List[UInt64] = [3, 7, 50]
    for _ in range(1000):
        var length = Int(nx(r) % 300)
        var modulus = moduli[Int(nx(r) % 3)]
        var v = List[KI]()
        for i in range(length):
            v.append(KI(nx(r) % modulus, UInt32(i)))
        small_sort_unstable_by(v, lt_key)
        out += "S " + String(length)
        for i in range(length):
            out += " " + String(v[i].key) + ":" + String(v[i].idx)
        out += "\n"
    print(out, end="")
