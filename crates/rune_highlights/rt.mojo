# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/rt.rs (native_rt)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What the translated module calls: little-endian memory access on the linear memory (a `List[UInt8]`),
`memory.grow`, `memory.copy`, `memory.fill`, the wrapping integer operations, and the i8x16 lanes.

A trap (an access out of bounds, an `unreachable`, the fuel budget spent) raises, which the highlighter
turns into no highlights (as Rust's `catch_unwind` does).
"""

from std.bit import count_leading_zeros, count_trailing_zeros, pop_count

comptime PAGE = 65536
comptime MAX_PAGES = 65536
comptime V128 = SIMD[DType.uint8, 16]

comptime FUEL_BASE: Int64 = 1 << 22
comptime FUEL_PER_BYTE: Int64 = 32


def trap() raises:
    """`rt::trap`: the module hit an `unreachable` or an out-of-bounds access."""
    raise Error("highlights: wasm trap")


def fuel_budget(mem_len: Int) -> Int64:
    """Fuel for one call whose linear memory is `mem_len` bytes."""
    return FUEL_BASE + FUEL_PER_BYTE * Int64(mem_len)


def _at(a: Int32, off: Int, n: Int, mem_len: Int) raises -> Int:
    """Start of an `n`-byte access at `(a as u32) + off`; traps when it does not fit in `mem_len` bytes."""
    var at = Int(a.cast[DType.uint32]()) + off
    if at + n > mem_len:
        trap()
    return at


def ld8u(mem: List[UInt8], a: Int32, off: Int) raises -> Int32:
    var at = _at(a, off, 1, len(mem))
    return Int32(mem[at])


def ld16u(mem: List[UInt8], a: Int32, off: Int) raises -> Int32:
    var at = _at(a, off, 2, len(mem))
    return Int32(Int(mem[at]) | (Int(mem[at + 1]) << 8))


def ld16s(mem: List[UInt8], a: Int32, off: Int) raises -> Int32:
    var at = _at(a, off, 2, len(mem))
    var u = Int(mem[at]) | (Int(mem[at + 1]) << 8)
    if u >= 32768:
        u -= 65536
    return Int32(u)


def ld32(mem: List[UInt8], a: Int32, off: Int) raises -> Int32:
    var at = _at(a, off, 4, len(mem))
    var u: UInt32 = 0
    for k in range(4):
        u |= UInt32(mem[at + k]) << UInt32(8 * k)
    return u.cast[DType.int32]()


def ld64(mem: List[UInt8], a: Int32, off: Int) raises -> Int64:
    var at = _at(a, off, 8, len(mem))
    var u: UInt64 = 0
    for k in range(8):
        u |= UInt64(mem[at + k]) << UInt64(8 * k)
    return u.cast[DType.int64]()


def ld128(mem: List[UInt8], a: Int32, off: Int) raises -> V128:
    var at = _at(a, off, 16, len(mem))
    var v = V128(0)
    for k in range(16):
        v[k] = mem[at + k]
    return v


def st8(mut mem: List[UInt8], a: Int32, off: Int, v: Int32) raises:
    var at = _at(a, off, 1, len(mem))
    mem[at] = UInt8(v.cast[DType.uint8]())


def st16(mut mem: List[UInt8], a: Int32, off: Int, v: Int32) raises:
    var at = _at(a, off, 2, len(mem))
    var u = v.cast[DType.uint32]()
    for k in range(2):
        mem[at + k] = UInt8((u >> UInt32(8 * k)).cast[DType.uint8]())


def st32(mut mem: List[UInt8], a: Int32, off: Int, v: Int32) raises:
    var at = _at(a, off, 4, len(mem))
    var u = v.cast[DType.uint32]()
    for k in range(4):
        mem[at + k] = UInt8((u >> UInt32(8 * k)).cast[DType.uint8]())


def st64(mut mem: List[UInt8], a: Int32, off: Int, v: Int64) raises:
    var at = _at(a, off, 8, len(mem))
    var u = v.cast[DType.uint64]()
    for k in range(8):
        mem[at + k] = UInt8((u >> UInt64(8 * k)).cast[DType.uint8]())


def st128(mut mem: List[UInt8], a: Int32, off: Int, v: V128) raises:
    var at = _at(a, off, 16, len(mem))
    for k in range(16):
        mem[at + k] = v[k]


def mem_grow(mut mem: List[UInt8], pages: Int32) -> Int32:
    """`memory.grow`: the old size in pages, or -1."""
    var old = len(mem) // PAGE
    var add = Int(pages.cast[DType.uint32]())
    var new = old + add
    if new > MAX_PAGES:
        return -1
    var new_bytes = new * PAGE
    mem.resize(new_bytes, UInt8(0))
    return Int32(old)


def _range_ok(mem_len: Int, at: Int, n: Int) raises:
    if at + n > mem_len:
        trap()


def mem_copy(mut mem: List[UInt8], dst: Int32, src: Int32, n: Int32) raises:
    var d = Int(dst.cast[DType.uint32]())
    var s = Int(src.cast[DType.uint32]())
    var cnt = Int(n.cast[DType.uint32]())
    _range_ok(len(mem), d, cnt)
    _range_ok(len(mem), s, cnt)
    if d == s or cnt == 0:
        return
    var tmp = List[UInt8](length=cnt, fill=UInt8(0))
    for k in range(cnt):
        tmp[k] = mem[s + k]
    for k in range(cnt):
        mem[d + k] = tmp[k]


def mem_fill(mut mem: List[UInt8], dst: Int32, v: Int32, n: Int32) raises:
    var d = Int(dst.cast[DType.uint32]())
    var cnt = Int(n.cast[DType.uint32]())
    _range_ok(len(mem), d, cnt)
    var byte = UInt8(v.cast[DType.uint8]())
    for k in range(cnt):
        mem[d + k] = byte


# ---------------------------------------------------------------- integer ops

def udiv(a: UInt32, b: UInt32) raises -> UInt32:
    """`checked_div(b).unwrap_or_else(|| trap())` on u32."""
    if b == 0:
        trap()
    return a // b


def urem(a: UInt32, b: UInt32) raises -> UInt32:
    """`checked_rem(b).unwrap_or_else(|| trap())` on u32."""
    if b == 0:
        trap()
    return a % b


def wshl(x: Int32, n: UInt32) -> Int32:
    return x << (n & UInt32(31)).cast[DType.int32]()


def wshl(x: UInt32, n: UInt32) -> UInt32:
    return x << (n & UInt32(31))


def wshl(x: Int64, n: UInt32) -> Int64:
    return x << (n & UInt32(63)).cast[DType.int64]()


def wshl(x: UInt64, n: UInt32) -> UInt64:
    return x << (n & UInt32(63)).cast[DType.uint64]()


def wshr(x: Int32, n: UInt32) -> Int32:
    return x >> (n & UInt32(31)).cast[DType.int32]()


def wshr(x: UInt32, n: UInt32) -> UInt32:
    return x >> (n & UInt32(31))


def wshr(x: Int64, n: UInt32) -> Int64:
    return x >> (n & UInt32(63)).cast[DType.int64]()


def wshr(x: UInt64, n: UInt32) -> UInt64:
    return x >> (n & UInt32(63)).cast[DType.uint64]()


def clz(x: Int32) -> UInt32:
    return UInt32(count_leading_zeros(x.cast[DType.uint32]()))


def clz(x: UInt32) -> UInt32:
    return UInt32(count_leading_zeros(x))


def clz(x: Int64) -> UInt32:
    return UInt32(count_leading_zeros(x.cast[DType.uint64]()))


def clz(x: UInt64) -> UInt32:
    return UInt32(count_leading_zeros(x))


def ctz(x: Int32) -> UInt32:
    return UInt32(count_trailing_zeros(x.cast[DType.uint32]()))


def ctz(x: UInt32) -> UInt32:
    return UInt32(count_trailing_zeros(x))


def ctz(x: Int64) -> UInt32:
    return UInt32(count_trailing_zeros(x.cast[DType.uint64]()))


def ctz(x: UInt64) -> UInt32:
    return UInt32(count_trailing_zeros(x))


def popcnt(x: Int32) -> UInt32:
    return UInt32(pop_count(x.cast[DType.uint32]()))


def popcnt(x: UInt32) -> UInt32:
    return UInt32(pop_count(x))


def popcnt(x: Int64) -> UInt32:
    return UInt32(pop_count(x.cast[DType.uint64]()))


def popcnt(x: UInt64) -> UInt32:
    return UInt32(pop_count(x))


def rotl(x: UInt32, n: UInt32) -> UInt32:
    var k = n & UInt32(31)
    return (x << k) | (x >> ((UInt32(32) - k) & UInt32(31)))


def rotl(x: UInt64, n: UInt32) -> UInt64:
    var k = n & UInt32(63)
    return (x << k.cast[DType.uint64]()) | (x >> ((UInt32(64) - k) & UInt32(63)).cast[DType.uint64]())


# ---------------------------------------------------------------- i8x16 lanes

def bitmask(v: V128) -> Int32:
    """`i8x16.bitmask`: bit `i` is the sign bit of lane `i`."""
    var r: Int32 = 0
    for i in range(16):
        if v[i] >= 128:
            r |= Int32(1) << Int32(i)
    return r


def lanes_eq(a: V128, b: V128) -> V128:
    return a.eq(b).select(V128(255), V128(0))


def lanes_ne(a: V128, b: V128) -> V128:
    return a.ne(b).select(V128(255), V128(0))


def lanes_lt(a: V128, b: V128) -> V128:
    return a.lt(b).select(V128(255), V128(0))


def lanes_gt(a: V128, b: V128) -> V128:
    return a.gt(b).select(V128(255), V128(0))


def lanes_le(a: V128, b: V128) -> V128:
    return a.le(b).select(V128(255), V128(0))


def lanes_ge(a: V128, b: V128) -> V128:
    return a.ge(b).select(V128(255), V128(0))


def lanes_gt_i8(a: V128, b: V128) -> V128:
    """`x as i8 > y as i8` on each lane."""
    var sa = a.cast[DType.int8]()
    var sb = b.cast[DType.int8]()
    return sa.gt(sb).select(V128(255), V128(0))


# ---------------------------------------------------------------- embedded alias table (new_patched)

comptime ALIAS_TABLE_OFFSET = 6976
comptime ALIAS_TABLE_LEN = 2698
comptime ALIAS_TABLE_BUCKETS = 19
comptime ALIAS_TABLE_HEADER_LEN = (ALIAS_TABLE_BUCKETS + 1) * 2


def _disabled_expected() -> List[Tuple[UInt8, String]]:
    """`EXPECTED_DISABLED_ENTRIES` of rt.rs: `(lang_id, tag)` entries the embedded table disables."""
    var out = List[Tuple[UInt8, String]]()
    out.append((UInt8(9), String("adoc")))
    out.append((UInt8(9), String("asciidoc")))
    out.append((UInt8(80), String("imba")))
    out.append((UInt8(105), String("marko")))
    out.append((UInt8(143), String("rst")))
    out.append((UInt8(143), String("restructuredtext")))
    return out^


def _is_disabled_id(id: UInt8) -> Bool:
    return id == 9 or id == 80 or id == 105 or id == 143


def _u16_at(t: List[UInt8], at: Int) -> Int:
    return Int(t[at]) | (Int(t[at + 1]) << 8)


def disable_embedded_aliases(mut mem: List[UInt8]) raises -> Bool:
    """Zeroes the disabled lexer ids in the embedded fence-alias table at `ALIAS_TABLE_OFFSET` of `mem`.

    Returns `False` without changing `mem` when the table's layout is not the expected one (rt.rs
    `disable_cached_embedded_aliases` without its cache).
    """
    if len(mem) < ALIAS_TABLE_OFFSET + ALIAS_TABLE_LEN:
        return False
    var base = ALIAS_TABLE_OFFSET
    if _u16_at(mem, base) != ALIAS_TABLE_HEADER_LEN or _u16_at(mem, base + ALIAS_TABLE_HEADER_LEN - 2) != ALIAS_TABLE_LEN:
        return False
    var expected = _disabled_expected()
    var targets = List[Int](length=len(expected), fill=0)
    var seen = List[Bool](length=len(expected), fill=False)
    var count = 0
    for ln in range(ALIAS_TABLE_BUCKETS):
        var s_off = base + ln * 2
        var start = _u16_at(mem, s_off)
        var end = _u16_at(mem, s_off + 2)
        var stride = ln + 1
        if end < start or end > ALIAS_TABLE_LEN or (end - start) % stride != 0:
            return False
        var off = start
        while off < end:
            var id = mem[base + off]
            if _is_disabled_id(id):
                var found = -1
                for slot in range(len(expected)):
                    if expected[slot][0] != id or expected[slot][1].byte_length() != stride - 1:
                        continue
                    var tag = expected[slot][1]
                    var same = True
                    var tb = tag.as_bytes()
                    for k in range(stride - 1):
                        if mem[base + off + 1 + k] != tb[k]:
                            same = False
                            break
                    if same:
                        found = slot
                        break
                if found < 0 or seen[found]:
                    return False
                seen[found] = True
                targets[found] = base + off
                count += 1
            off += stride
    if count != len(expected):
        return False
    for slot in range(len(expected)):
        mem[targets[slot]] = 0
    return True
