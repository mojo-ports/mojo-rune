# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-alloc/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden printer matching the scratch Rust crate (alloc_golden)."""
from rune_alloc.alloc_hash import FxHasher, hash_bytes, hash_bytes_with_seed
from rune_alloc.alloc_memchr import memchr, memchr2, memchr3, memrchr, memrchr2, memrchr3, memmem, rmemmem
from rune_alloc.alloc_sort import Sortable, small_sort_unstable_erased, sort_by_u64_key_stable, f32_sort_key_bits


def nx(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


struct KV(Sortable):
    var keys: List[UInt64]
    var idx: List[Int]

    def __init__(out self):
        self.keys = List[UInt64]()
        self.idx = List[Int]()

    def lt(mut self, a: Int, b: Int) -> Bool:
        return self.keys[a] < self.keys[b]

    def swap(mut self, a: Int, b: Int):
        self.keys.swap_elements(a, b)
        self.idx.swap_elements(a, b)


def join(keys: List[UInt64], idx: List[Int]) -> String:
    var s = String()
    for i in range(len(keys)):
        if i > 0:
            s += ","
        s += String(keys[i]) + ":" + String(idx[i])
    return s


def main() raises:
    var r = UInt64(0x9E3779B97F4A7C15)
    var out = String()
    for _ in range(100000):
        var length = Int(nx(r) % 70)
        var b = List[UInt8]()
        for _ in range(length):
            b.append(UInt8(nx(r) & 255))
        var seed = nx(r)
        var s3 = nx(r) % 3
        out += "H " + String(hash_bytes(b)) + " " + String(hash_bytes_with_seed(b, seed)) + " " + String(hash_bytes_with_seed(b, s3)) + "\n"
        var h = FxHasher.with_seed(seed)
        h.write_u8(UInt8(length & 255))
        h.write_u16(UInt16(seed & 0xFFFF))
        h.write_u32(UInt32(seed & 0xFFFF_FFFF))
        h.write_u64(seed)
        h.write_u128(UInt64(length), seed)
        h.write_usize(length)
        h.write(Span(b))
        out += "F " + String(h.finish()) + "\n"
    var alpha: List[UInt8] = [0, 1, 2, 0x7F, 0x80, 0xFF, 97]
    for _ in range(100000):
        var length = Int(nx(r) % 40)
        var h = List[UInt8]()
        for _ in range(length):
            h.append(alpha[Int(nx(r) % 7)])
        var n1 = alpha[Int(nx(r) % 7)]
        var n2 = alpha[Int(nx(r) % 7)]
        var n3 = alpha[Int(nx(r) % 7)]
        var nl = Int(nx(r) % 6)
        var needle = List[UInt8]()
        var from_h = False
        if length >= nl:
            from_h = nx(r) % 2 == 0
        if from_h:
            var st = 0
            if length != nl:
                st = Int(nx(r) % UInt64(length - nl + 1))
            for k in range(nl):
                needle.append(h[st + k])
        else:
            for _ in range(nl):
                needle.append(alpha[Int(nx(r) % 7)])
        var hs = Span(h)
        var ns = Span(needle)
        out += "M " + String(memchr(n1, hs)) + " " + String(memchr2(n1, n2, hs)) + " " + String(memchr3(n1, n2, n3, hs)) + " " + String(memrchr(n1, hs)) + " " + String(memrchr2(n1, n2, hs)) + " " + String(memrchr3(n1, n2, n3, hs)) + " " + String(memmem(hs, ns)) + " " + String(rmemmem(hs, ns)) + "\n"
    for _ in range(3000):
        var length = Int(nx(r) % 100)
        var kv = KV()
        for i in range(length):
            kv.keys.append(nx(r) % 7)
            kv.idx.append(i)
        small_sort_unstable_erased(length, kv)
        out += "S " + join(kv.keys, kv.idx) + "\n"
        var keys = List[UInt64]()
        var idx = List[Int]()
        for i in range(length):
            keys.append(nx(r) % 5)
            idx.append(i)
        sort_by_u64_key_stable(idx, keys)
        # reorder keys the same way (keys are stable-sorted by themselves)
        var sorted_keys = List[UInt64]()
        for i in range(length):
            sorted_keys.append(keys[idx[i]])
        out += "T " + join(sorted_keys, idx) + "\n"
    for _ in range(100000):
        var bits = UInt32(nx(r) & 0xFFFF_FFFF)
        out += "K " + String(bits) + " " + String(f32_sort_key_bits(bits)) + "\n"
    print(out, end="")
