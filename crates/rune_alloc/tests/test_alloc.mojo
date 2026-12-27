# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-alloc/tests/primitives.rs and src/sort_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_not_equal
from rune_alloc.alloc_hash import FxHasher, hash_bytes, hash_bytes_with_seed
from rune_alloc.alloc_memchr import memchr, memchr2, memchr3, memrchr, memrchr2, memrchr3, memmem, rmemmem
from rune_alloc.alloc_flags import Flags, FlagTable
from rune_alloc.alloc_sort import (
    Sortable,
    small_sort_unstable_erased,
    sort_by_u64_key_stable,
    sort_u64,
    sort_u32,
    sort_usize,
    sort_u64_u32_pairs,
    PairU64U32,
    f32_sort_key_bits,
    apply_u64_key_permutation,
)


def bytes_of(s: StringLiteral) -> List[UInt8]:
    var l = List[UInt8]()
    for b in s.as_bytes():
        l.append(b)
    return l^


def test_fx_hasher_lengths_seeds() raises:
    var seen = List[UInt64]()
    for length in range(65):
        var data = List[UInt8]()
        for i in range(length):
            data.append(UInt8((i * 31 + 7) & 255))
        var h0 = hash_bytes(Span(data))
        assert_equal(h0, hash_bytes_with_seed(Span(data), 0))
        assert_not_equal(h0, hash_bytes_with_seed(Span(data), 1))
        for s in seen:
            assert_not_equal(s, h0)
        seen.append(h0)
    var a = FxHasher()
    var b = FxHasher.with_seed(0)
    var name = bytes_of("rune-alloc")
    for k in range(2):
        var h = a if k == 0 else b
        h.write_u8(1)
        h.write_u16(2)
        h.write_u32(3)
        h.write_u64(4)
        h.write_u128(5, 0)
        h.write_usize(6)
        h.write(Span(name))
        if k == 0:
            a = h
        else:
            b = h
    assert_equal(a.finish(), b.finish())
    assert_not_equal(FxHasher().finish(), FxHasher.with_seed(42).finish())


def test_memchr_family() raises:
    var empty = List[UInt8]()
    var e = Span(empty)
    assert_equal(memchr(97, e), -1)
    assert_equal(memchr2(97, 98, e), -1)
    assert_equal(memchr3(97, 98, 99, e), -1)
    assert_equal(memrchr(97, e), -1)
    assert_equal(memrchr2(97, 98, e), -1)
    assert_equal(memrchr3(97, 98, 99, e), -1)

    var backing = List[UInt8](length=48, fill=46)
    var x = UInt8(120)
    for align in range(8):
        for length in range(33):
            for i in range(48):
                backing[i] = 46
            var s = Span(backing)[align : align + length]
            assert_equal(memchr(x, s), -1)
            assert_equal(memrchr(x, s), -1)
            for pos in range(length):
                backing[align + pos] = x
                var s2 = Span(backing)[align : align + length]
                assert_equal(memchr(x, s2), pos)
                assert_equal(memrchr(x, s2), pos)
                assert_equal(memchr2(121, x, s2), pos)
                assert_equal(memrchr2(121, x, s2), pos)
                assert_equal(memchr3(122, 121, x, s2), pos)
                assert_equal(memrchr3(122, 121, x, s2), pos)
                backing[align + pos] = 46

    var w = bytes_of("..a.b.c.")
    assert_equal(memchr2(98, 97, Span(w)), 2)
    assert_equal(memrchr2(98, 97, Span(w)), 4)
    assert_equal(memchr3(99, 98, 97, Span(w)), 2)
    assert_equal(memrchr3(99, 98, 97, Span(w)), 6)

    var needles: List[UInt8] = [0x00, 0x01, 0x7F, 0x80, 0xFE, 0xFF]
    for n in needles:
        var buf = List[UInt8](length=8, fill=n ^ 2)
        buf[0] = n
        buf[1] = n ^ 1
        assert_equal(memrchr(n, Span(buf)), 0)
        assert_equal(memchr(n, Span(buf)), 0)

    var none = bytes_of("")
    assert_equal(memmem(Span(none), Span(none)), 0)
    assert_equal(rmemmem(Span(none), Span(none)), 0)
    var abc = bytes_of("abc")
    assert_equal(memmem(Span(abc), Span(none)), 0)
    assert_equal(rmemmem(Span(abc), Span(none)), 3)
    var ab = bytes_of("ab")
    assert_equal(memmem(Span(ab), Span(abc)), -1)
    assert_equal(rmemmem(Span(ab), Span(abc)), -1)
    var b = bytes_of("b")
    assert_equal(memmem(Span(abc), Span(b)), 1)
    var ababa = bytes_of("ababa")
    assert_equal(rmemmem(Span(ababa), Span(b)), 3)
    var aaaa = bytes_of("aaaa")
    var aa = bytes_of("aa")
    assert_equal(memmem(Span(aaaa), Span(aa)), 0)
    assert_equal(rmemmem(Span(aaaa), Span(aa)), 2)
    var ayyyb = bytes_of("ayyyb")
    var h1 = bytes_of("axxxb_ayyyb_azzzb")
    var h2 = bytes_of("axxxb_ayyyb_ayyyb")
    assert_equal(memmem(Span(h1), Span(ayyyb)), 6)
    assert_equal(rmemmem(Span(h2), Span(ayyyb)), 12)
    var ef = bytes_of("ef")
    var h3 = bytes_of("0123456789abcdef")
    var h4 = bytes_of("ef23456789abcdef")
    assert_equal(memmem(Span(h3), Span(ef)), 14)
    assert_equal(rmemmem(Span(h4), Span(ef)), 14)
    assert_equal(memmem(Span(h4), Span(ef)), 0)


def perm_table() -> FlagTable:
    var t = FlagTable()
    t.add("NONE", 0)
    t.add("READ", 1)
    t.add("WRITE", 2)
    t.add("EXEC", 4)
    t.add("RW", 3)
    return t^


def names_of(f: Flags) -> List[String]:
    var out = List[String]()
    var it = f.iter_names()
    while True:
        var n = it.next()
        if not n:
            break
        out.append(n.value().name)
    return out^


def test_bitflags_semantics() raises:
    var base = Flags(perm_table(), 0)
    var READ = base.from_bits_retain(1)
    var WRITE = base.from_bits_retain(2)
    var EXEC = base.from_bits_retain(4)
    var RW = base.from_bits_retain(3)
    var ALL = base.all()
    assert_equal(base.empty(), base)
    assert_equal(ALL.bits(), 7)
    assert_equal(READ.union(WRITE), RW)
    assert_true(base.is_empty())
    assert_true(ALL.is_all())
    assert_false(RW.is_all())

    assert_equal(base.from_bits(5).value(), READ | EXEC)
    assert_false(Bool(base.from_bits(8)))
    assert_equal(base.from_bits_truncate(13), READ | EXEC)
    var retained = base.from_bits_retain(0x81)
    assert_equal(retained.bits(), 0x81)
    assert_true(retained.contains_unknown_bits())
    assert_false(READ.contains_unknown_bits())
    retained.truncate()
    assert_equal(retained, READ)

    var f = READ.copy()
    assert_true(f.contains(READ))
    assert_true(f.contains(base.empty()))
    assert_false(f.contains(RW))
    assert_true(f.intersects(RW))
    assert_false(f.intersects(base.empty()))
    f.insert(WRITE)
    assert_equal(f, RW)
    f.toggle(WRITE | EXEC)
    assert_equal(f, READ | EXEC)
    f.set(WRITE, True)
    f.set(READ, False)
    assert_equal(f, WRITE | EXEC)
    f.remove(EXEC)
    assert_equal(f, WRITE)

    assert_equal(RW & (WRITE | EXEC), WRITE)
    assert_equal(RW ^ (WRITE | EXEC), READ | EXEC)
    assert_equal(base.all() - WRITE, READ | EXEC)
    assert_equal(~READ, WRITE | EXEC)

    var op = READ.copy()
    op.insert(WRITE)
    op = op & (WRITE | EXEC)
    op = op ^ EXEC
    op.remove(WRITE)
    assert_equal(op, EXEC)
    op.clear()
    assert_true(op.is_empty())

    var ext = base.empty()
    ext.extend([UInt64(2), UInt64(4)])
    assert_equal(ext, WRITE | EXEC)

    var names = names_of(base.all())
    assert_equal(len(names), 3)
    assert_equal(names[0], "READ")
    assert_equal(names[1], "WRITE")
    assert_equal(names[2], "EXEC")


def test_bitflags_overlap_and_cfg() raises:
    var t = FlagTable()
    t.add("A", 1)
    t.add("AB", 3)
    var o = Flags(t^, 0)
    var both = names_of(o.from_bits_retain(3))
    assert_equal(len(both), 2)
    assert_equal(both[0], "A")
    assert_equal(both[1], "AB")
    var only_a = names_of(o.from_bits_retain(1))
    assert_equal(len(only_a), 1)

    var g = FlagTable()
    g.add("ON", 1)
    g.add("OFF", 0xFF, False)
    g.add("ALSO_OFF", 0xFF, False)
    g.add("LEGACY", 4)
    var gated = Flags(g^, 0)
    assert_equal(gated.all().bits(), 5)
    assert_false(Bool(gated.from_bits(7)))
    var gn = names_of(gated.all())
    assert_equal(len(gn), 2)
    assert_equal(gn[0], "ON")
    assert_equal(gn[1], "LEGACY")


def test_bitflags_from_name_iter_and_fmt() raises:
    var t = FlagTable()
    t.add("ZERO", 0)
    t.add("A", 1)
    t.add("B", 2)
    t.add("C", 4)
    t.add("AB", 3)
    t.add("OFF", 8, False)
    var m = Flags(t^, 0)
    assert_equal(m.from_name("B").value().bits(), 2)
    assert_equal(m.from_name("ZERO").value().bits(), 0)
    assert_equal(m.from_name("AB").value().bits(), 3)
    assert_false(Bool(m.from_name("")))
    assert_false(Bool(m.from_name("OFF")))
    assert_false(Bool(m.from_name("D")))

    var mixed = m.from_bits_retain(1 | 4 | 0x80)
    assert_equal(mixed.iter_names().remaining, mixed.bits())
    var names = mixed.iter_names()
    assert_equal(names.remaining, mixed.bits())
    var n1 = names.next().value()
    assert_equal(n1.name, "A")
    assert_equal(n1.bits, 1)
    assert_equal(names.remaining, UInt64(4 | 0x80))
    var n2 = names.next().value()
    assert_equal(n2.name, "C")
    assert_equal(names.remaining, UInt64(0x80))
    assert_false(Bool(names.next()))
    assert_equal(names.remaining, UInt64(0x80))

    var it = mixed.iter()
    var vals = List[UInt64]()
    while True:
        var v = it.next()
        if not v:
            break
        vals.append(v.value())
    assert_equal(len(vals), 3)
    assert_equal(vals[0], 1)
    assert_equal(vals[1], 4)
    assert_equal(vals[2], 0x80)
    var back = m.empty()
    back.extend(vals)
    assert_equal(back, mixed)
    var ei = m.empty().iter()
    assert_false(Bool(ei.next()))
    var en = m.empty().iter_names()
    assert_false(Bool(en.next()))

    assert_equal(bin(1 | 4)[byte=2:], "101")
    assert_equal(oct(m.all().bits())[byte=2:], "7")
    assert_equal(hex(UInt64(0x2A))[byte=2:], "2a")


struct Checked(Sortable):
    var data: List[Int64]
    var comparisons: Int
    var self_compared: Bool

    def __init__(out self, var data: List[Int64]):
        self.data = data^
        self.comparisons = 0
        self.self_compared = False

    def lt(mut self, a: Int, b: Int) -> Bool:
        if a == b:
            self.self_compared = True
        self.comparisons += 1
        return self.data[a] < self.data[b]

    def swap(mut self, a: Int, b: Int):
        self.data.swap_elements(a, b)


def next_u64(mut state: UInt64) -> UInt64:
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return x


def test_integer_sorts() raises:
    var rng = UInt64(0x9E3779B97F4A7C15)
    for length in range(200):
        var a = List[UInt64]()
        for _ in range(length):
            a.append(next_u64(rng) % 50)
        var b = List[UInt32]()
        var c = List[Int]()
        for i in range(length):
            b.append(UInt32(a[i]))
            c.append(Int(a[i]))
        sort_u64(a)
        sort_u32(b)
        sort_usize(c)
        for i in range(1, length):
            assert_true(a[i - 1] <= a[i])
            assert_true(b[i - 1] <= b[i])
            assert_true(c[i - 1] <= c[i])
        for i in range(length):
            assert_equal(UInt64(b[i]), a[i])
            assert_equal(UInt64(c[i]), a[i])
    var d = List[PairU64U32]()
    for p in [(10, 0), (5, 1), (10, 2), (0, 3), (5, 4)]:
        d.append(PairU64U32(UInt64(p[0]), UInt32(p[1])))
    sort_u64_u32_pairs(d)
    var exp: List[Int] = [0, 5, 5, 10, 10]
    var expv: List[Int] = [3, 1, 4, 0, 2]
    for i in range(5):
        assert_equal(Int(d[i].key), exp[i])
        assert_equal(Int(d[i].value), expv[i])


def test_small_sort_erased() raises:
    var rng = UInt64(0x243F6A8885A308D3)
    for length in range(129):
        for shape in range(4):
            var original = List[Int64]()
            for i in range(length):
                if shape == 0:
                    original.append(Int64(i))
                elif shape == 1:
                    original.append(Int64(length - 1 - i))
                elif shape == 2:
                    original.append(-7)
                else:
                    original.append(Int64(next_u64(rng)))
            var expected = original.copy()
            # reference: insertion sort
            for i in range(1, length):
                var j = i
                while j > 0 and expected[j] < expected[j - 1]:
                    expected.swap_elements(j, j - 1)
                    j -= 1
            var chk = Checked(original^)
            small_sort_unstable_erased(length, chk)
            assert_false(chk.self_compared)
            if length < 2:
                assert_equal(chk.comparisons, 0)
            for i in range(length):
                assert_equal(chk.data[i], expected[i])
            # descending via negation
            var neg = List[Int64]()
            for i in range(length):
                neg.append(-expected[i])
            var chk2 = Checked(neg^)
            small_sort_unstable_erased(length, chk2)
            for i in range(length):
                if i > 0:
                    assert_true(chk2.data[i - 1] <= chk2.data[i])


def test_sort_by_u64_key_stable() raises:
    var rng = UInt64(0xD1B54A32D192ED03)
    var lens: List[Int] = [0, 1, 2, 19, 20, 21, 32, 33, 100, 500]
    for length in lens:
        for ks in range(5):
            var keys = List[UInt64]()
            for i in range(length):
                if ks == 0:
                    keys.append(UInt64(i // 3))
                elif ks == 1:
                    keys.append(UInt64((length - i) // 3))
                elif ks == 2:
                    keys.append(7)
                elif ks == 3:
                    keys.append(next_u64(rng) % 7)
                else:
                    keys.append(next_u64(rng))
            var data = List[Int]()
            for i in range(length):
                data.append(i)
            sort_by_u64_key_stable(data, keys)
            for i in range(1, length):
                var ka = keys[data[i - 1]]
                var kb = keys[data[i]]
                assert_true(ka < kb or (ka == kb and data[i - 1] < data[i]))


def test_apply_u64_key_permutation() raises:
    var rng = UInt64(0x13198A2E03707344)
    for length in range(129):
        var data = List[Int]()
        var pairs = List[PairU64U32]()
        for i in range(length):
            data.append(i)
            pairs.append(PairU64U32(next_u64(rng) % 11, UInt32(i)))
        var keys = List[UInt64]()
        for i in range(length):
            keys.append(pairs[i].key)
        apply_u64_key_permutation(data, pairs)
        for i in range(length):
            assert_equal(pairs[i].value, 0xFFFF_FFFF)
        for i in range(1, length):
            var ka = keys[data[i - 1]]
            var kb = keys[data[i]]
            assert_true(ka < kb or (ka == kb and data[i - 1] < data[i]))


def test_f32_sort_key_matches_total_cmp() raises:
    var samples: List[UInt32] = [
        0xFFFF_FFFF, 0xFFC0_0000, 0xFF80_0001, 0xFF80_0000, 0xFF7F_FFFF, 0xBFC0_0000,
        0x8080_0000, 0x8000_0001, 0x8000_0000, 0, 1, 0x0080_0000, 0x3FC0_0000,
        0x7F7F_FFFF, 0x7F80_0000, 0x7F80_0001, 0x7FC0_0000, 0x7FFF_FFFF,
    ]
    # samples are listed in total order, so keys must be strictly ascending
    for i in range(1, len(samples)):
        assert_true(f32_sort_key_bits(samples[i - 1]) < f32_sort_key_bits(samples[i]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
