# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Byte-string helpers standing in for Rust `&str` / `String`, plus Rust's `sort_unstable` (ipnsort).

`SV` is a borrowed view (pointer + length) like `&str`; the caller keeps the owner alive and unmodified
for the view's lifetime, exactly the guarantee the Rust borrow checker gives upstream. `Buf` is a
growable owned byte buffer like `String`.
"""

comptime BP = Pointer[UInt8, MutUntrackedOrigin]


@always_inline
def utf8_len(b0: UInt8) -> Int:
    if b0 < 0x80:
        return 1
    if b0 < 0xE0:
        return 2
    if b0 < 0xF0:
        return 3
    return 4


@always_inline
def cp_len(cp: UInt32) -> Int:
    if cp < 0x80:
        return 1
    if cp < 0x800:
        return 2
    if cp < 0x10000:
        return 3
    return 4


struct SV(Copyable, ImplicitlyCopyable, Movable):
    """Borrowed UTF-8 text (`&str`)."""

    var p: BP
    var n: Int

    @always_inline
    def __init__(out self, p: BP, n: Int):
        self.p = p
        self.n = n

    @staticmethod
    def empty() -> SV:
        return SV(BP(unsafe_from_address=1), 0)

    @staticmethod
    def of(s: String) -> SV:
        """Views the bytes of `s` (the caller keeps `s` alive)."""
        return SV(s.unsafe_ptr().unsafe_mut_cast[True]().unsafe_origin_cast[MutUntrackedOrigin](), s.byte_length())

    @always_inline
    def at(self, i: Int) -> UInt8:
        return self.p.unsafe_load(i)

    @always_inline
    def is_empty(self) -> Bool:
        return self.n == 0

    @always_inline
    def sub(self, a: Int, b: Int) -> SV:
        """`&s[a..b]`."""
        return SV(self.p.unsafe_offset(a), b - a)

    @always_inline
    def from_(self, a: Int) -> SV:
        """`&s[a..]`."""
        return SV(self.p.unsafe_offset(a), self.n - a)

    @always_inline
    def upto(self, b: Int) -> SV:
        """`&s[..b]`."""
        return SV(self.p, b)

    def to_string(self) -> String:
        var out = List[UInt8](capacity=self.n)
        for i in range(self.n):
            out.append(self.p.unsafe_load(i))
        return String(unsafe_from_utf8=Span(out))

    @always_inline
    def eq(self, o: SV) -> Bool:
        if self.n != o.n:
            return False
        for i in range(self.n):
            if self.p.unsafe_load(i) != o.p.unsafe_load(i):
                return False
        return True

    def cmp(self, o: SV) -> Int:
        """Lexicographic byte comparison: -1, 0, 1 (`str::cmp`)."""
        var m = min(self.n, o.n)
        for i in range(m):
            var a = self.p.unsafe_load(i)
            var b = o.p.unsafe_load(i)
            if a != b:
                return -1 if a < b else 1
        if self.n == o.n:
            return 0
        return -1 if self.n < o.n else 1

    @always_inline
    def lt(self, o: SV) -> Bool:
        return self.cmp(o) < 0

    @always_inline
    def starts_with(self, o: SV) -> Bool:
        if o.n > self.n:
            return False
        for i in range(o.n):
            if self.p.unsafe_load(i) != o.p.unsafe_load(i):
                return False
        return True

    @always_inline
    def ends_with(self, o: SV) -> Bool:
        if o.n > self.n:
            return False
        var off = self.n - o.n
        for i in range(o.n):
            if self.p.unsafe_load(off + i) != o.p.unsafe_load(i):
                return False
        return True

    def is_ascii(self) -> Bool:
        for i in range(self.n):
            if self.p.unsafe_load(i) >= 0x80:
                return False
        return True

    def find_from(self, pat: SV, start: Int) -> Int:
        """First byte offset >= `start` where `pat` occurs, or -1 (non-empty `pat`)."""
        if pat.n == 0 or pat.n > self.n:
            return -1
        var first = pat.p.unsafe_load(0)
        var last_start = self.n - pat.n
        var i = start
        while i <= last_start:
            if self.p.unsafe_load(i) == first:
                var ok = True
                for k in range(1, pat.n):
                    if self.p.unsafe_load(i + k) != pat.p.unsafe_load(k):
                        ok = False
                        break
                if ok:
                    return i
            i += 1
        return -1

    def contains_byte(self, b: UInt8) -> Bool:
        for i in range(self.n):
            if self.p.unsafe_load(i) == b:
                return True
        return False

    def count_chars(self) -> Int:
        var c = 0
        for i in range(self.n):
            if (self.p.unsafe_load(i) & 0xC0) != 0x80:
                c += 1
        return c

    @always_inline
    def cp_at(self, i: Int) -> UInt32:
        """Decodes the scalar starting at byte offset `i`."""
        var b0 = UInt32(self.p.unsafe_load(i))
        if b0 < 0x80:
            return b0
        if b0 < 0xE0:
            return ((b0 & 0x1F) << 6) | (UInt32(self.p.unsafe_load(i + 1)) & 0x3F)
        if b0 < 0xF0:
            return (
                ((b0 & 0x0F) << 12)
                | ((UInt32(self.p.unsafe_load(i + 1)) & 0x3F) << 6)
                | (UInt32(self.p.unsafe_load(i + 2)) & 0x3F)
            )
        return (
            ((b0 & 0x07) << 18)
            | ((UInt32(self.p.unsafe_load(i + 1)) & 0x3F) << 12)
            | ((UInt32(self.p.unsafe_load(i + 2)) & 0x3F) << 6)
            | (UInt32(self.p.unsafe_load(i + 3)) & 0x3F)
        )

    @always_inline
    def prev_start(self, end: Int) -> Int:
        """Byte offset of the scalar ending at `end` (`end > 0`)."""
        var i = end - 1
        while i > 0 and (self.p.unsafe_load(i) & 0xC0) == 0x80:
            i -= 1
        return i

    def chars(self) -> List[UInt32]:
        var out = List[UInt32](capacity=self.n)
        var i = 0
        while i < self.n:
            var b0 = self.p.unsafe_load(i)
            out.append(self.cp_at(i))
            i += utf8_len(b0)
        return out^

    def trim_ascii(self) -> SV:
        var a = 0
        var b = self.n
        while a < b and is_ascii_ws(self.p.unsafe_load(a)):
            a += 1
        while b > a and is_ascii_ws(self.p.unsafe_load(b - 1)):
            b -= 1
        return self.sub(a, b)

    def trim_ascii_start(self) -> SV:
        var a = 0
        while a < self.n and is_ascii_ws(self.p.unsafe_load(a)):
            a += 1
        return self.from_(a)

    def trim_end_set(self, c1: UInt8, c2: UInt8, c3: UInt8) -> SV:
        """`trim_end_matches([c1, c2, c3])`."""
        var b = self.n
        while b > 0:
            var c = self.p.unsafe_load(b - 1)
            if c == c1 or c == c2 or c == c3:
                b -= 1
            else:
                break
        return self.upto(b)


@always_inline
def is_ascii_ws(b: UInt8) -> Bool:
    """`u8::is_ascii_whitespace`: space, \\t, \\n, \\x0C, \\r."""
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


@always_inline
def is_ascii_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


@always_inline
def is_ascii_lower(b: UInt8) -> Bool:
    return b >= 97 and b <= 122


def sv_is(a: SV, lit: StaticString) -> Bool:
    """`a == "literal"`."""
    var b = lit.as_bytes()
    if a.n != len(b):
        return False
    for i in range(a.n):
        if a.at(i) != b[i]:
            return False
    return True


def sv_eq_ic(a: SV, lit: StaticString) -> Bool:
    """`a.eq_ignore_ascii_case("literal")` (the literal is lowercase)."""
    var b = lit.as_bytes()
    if a.n != len(b):
        return False
    for i in range(a.n):
        var c = a.at(i)
        if c >= 65 and c <= 90:
            c += 32
        if c != b[i]:
            return False
    return True


struct Lines(Copyable):
    """`str::lines()`: splits on `\\n`, stripping one `\\r` before it (a final unterminated segment is kept as is)."""

    var s: SV
    var pos: Int

    def __init__(out self, s: SV):
        self.s = s
        self.pos = 0

    def next(mut self) -> Optional[SV]:
        if self.pos >= self.s.n:
            return None
        var start = self.pos
        var i = start
        while i < self.s.n and self.s.at(i) != 10:
            i += 1
        if i >= self.s.n:
            self.pos = self.s.n
            return self.s.sub(start, self.s.n)
        self.pos = i + 1
        var end = i
        if end > start and self.s.at(end - 1) == 13:
            end -= 1
        return self.s.sub(start, end)


struct Words(Copyable):
    """`str::split_ascii_whitespace()` (cloneable by copying)."""

    var s: SV
    var pos: Int

    def __init__(out self, s: SV):
        self.s = s
        self.pos = 0

    def next(mut self) -> Optional[SV]:
        while self.pos < self.s.n and is_ascii_ws(self.s.at(self.pos)):
            self.pos += 1
        if self.pos >= self.s.n:
            return None
        var start = self.pos
        while self.pos < self.s.n and not is_ascii_ws(self.s.at(self.pos)):
            self.pos += 1
        return self.s.sub(start, self.pos)


struct Buf(Copyable, Movable):
    """Growable owned UTF-8 buffer (`String`)."""

    var d: List[UInt8]

    @always_inline
    def __init__(out self):
        self.d = List[UInt8]()

    def __init__(out self, s: SV):
        self.d = List[UInt8](capacity=s.n)
        self.push_sv(s)

    @always_inline
    def view(self) -> SV:
        return SV(self.d.unsafe_ptr().unsafe_mut_cast[True]().unsafe_origin_cast[MutUntrackedOrigin](), len(self.d))

    @always_inline
    def keep(self):
        """No-op use of the buffer: call after the last use of a `view()` of a local `Buf`, because Mojo
        destroys a local right after its last use (a view taken earlier would dangle)."""
        pass

    @always_inline
    def len(self) -> Int:
        return len(self.d)

    @always_inline
    def is_empty(self) -> Bool:
        return len(self.d) == 0

    @always_inline
    def clear(mut self):
        self.d.clear()

    @always_inline
    def truncate(mut self, n: Int):
        if n < len(self.d):
            self.d.shrink(n)

    @always_inline
    def push_byte(mut self, b: UInt8):
        self.d.append(b)

    def push_sv(mut self, s: SV):
        if s.n == 0:
            return
        var old = len(self.d)
        self.d.resize(old + s.n, 0)
        var dst = self.d.unsafe_ptr()
        for i in range(s.n):
            dst.unsafe_store(old + i, s.p.unsafe_load(i))

    def push_cp(mut self, cp: UInt32):
        if cp < 0x80:
            self.d.append(UInt8(cp))
        elif cp < 0x800:
            self.d.append(UInt8(0xC0 | (cp >> 6)))
            self.d.append(UInt8(0x80 | (cp & 0x3F)))
        elif cp < 0x10000:
            self.d.append(UInt8(0xE0 | (cp >> 12)))
            self.d.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
            self.d.append(UInt8(0x80 | (cp & 0x3F)))
        else:
            self.d.append(UInt8(0xF0 | (cp >> 18)))
            self.d.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
            self.d.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
            self.d.append(UInt8(0x80 | (cp & 0x3F)))

    def pop_byte(mut self):
        _ = self.d.pop()

    def capacity(self) -> Int:
        return self.d.capacity()

    def shrink_to(mut self, cap: Int):
        """`String::shrink_to`: drops spare capacity above `cap` (never below the length)."""
        var want = max(len(self.d), cap)
        if self.d.capacity() > want:
            var nd = List[UInt8](capacity=want)
            for i in range(len(self.d)):
                nd.append(self.d[i])
            self.d = nd^

    def to_string(self) -> String:
        return String(unsafe_from_utf8=Span(self.d))


def buf_of(s: String) -> Buf:
    var b = Buf()
    b.push_sv(SV.of(s))
    return b^


# ---------------------------------------------------------------------------------------------
# Number parsing (`str::parse::<uN>()`)
# ---------------------------------------------------------------------------------------------


def parse_unsigned(s: SV, max_val: UInt64) -> Optional[UInt64]:
    """`str::parse::<uN>()`: optional leading `+`, ASCII digits only, error on overflow past `max_val`."""
    var i = 0
    if s.n > 0 and s.at(0) == 43:
        i = 1
    if i >= s.n:
        return None
    var v: UInt64 = 0
    while i < s.n:
        var c = s.at(i)
        if not is_ascii_digit(c):
            return None
        var d = UInt64(c - 48)
        if v > (max_val - d) // 10:
            return None
        v = v * 10 + d
        i += 1
    return v


# ---------------------------------------------------------------------------------------------
# Rust `slice::sort_unstable_by_key` (ipnsort) on `UInt64` items ordered by `item >> 32`.
# Mirrors core::slice::sort::unstable for a 28-byte `Freeze + Copy` element (small_sort_general
# with sort4_stable, branchless cyclic Lomuto partition), so equal-key order matches Rust exactly.
# ---------------------------------------------------------------------------------------------


@always_inline
def _lt(a: UInt64, b: UInt64) -> Bool:
    return (a >> 32) < (b >> 32)


def _insert_tail(mut v: List[UInt64], begin: Int, tail: Int):
    var sift = tail - 1
    if not _lt(v[tail], v[sift]):
        return
    var tmp = v[tail]
    var dst = tail
    while True:
        v[dst] = v[sift]
        dst = sift
        if sift == begin:
            break
        sift -= 1
        if not _lt(tmp, v[sift]):
            break
    v[dst] = tmp


def _insertion_sort_shift_left(mut v: List[UInt64], base: Int, length: Int, offset: Int):
    var tail = base + offset
    var end = base + length
    while tail != end:
        _insert_tail(v, base, tail)
        tail += 1


def _sort4_stable(src: List[UInt64], s: Int, mut dst: List[UInt64], d: Int):
    var c1 = _lt(src[s + 1], src[s])
    var c2 = _lt(src[s + 3], src[s + 2])
    var a = s + (1 if c1 else 0)
    var b = s + (0 if c1 else 1)
    var c = s + 2 + (1 if c2 else 0)
    var dd = s + 2 + (0 if c2 else 1)
    var c3 = _lt(src[c], src[a])
    var c4 = _lt(src[dd], src[b])
    var mn = c if c3 else a
    var mx = b if c4 else dd
    var unknown_left = a if c3 else (c if c4 else b)
    var unknown_right = dd if c4 else (b if c3 else c)
    var c5 = _lt(src[unknown_right], src[unknown_left])
    var lo = unknown_right if c5 else unknown_left
    var hi = unknown_left if c5 else unknown_right
    var vmn = src[mn]
    var vlo = src[lo]
    var vhi = src[hi]
    var vmx = src[mx]
    dst[d] = vmn
    dst[d + 1] = vlo
    dst[d + 2] = vhi
    dst[d + 3] = vmx


def _bidirectional_merge(src: List[UInt64], length: Int, mut dst: List[UInt64], dbase: Int):
    var len_div_2 = length // 2
    var left = 0
    var right = len_div_2
    var d = dbase
    var left_rev = len_div_2 - 1
    var right_rev = length - 1
    var d_rev = dbase + length - 1
    for _ in range(len_div_2):
        # merge_up
        var is_l = not _lt(src[right], src[left])
        dst[d] = src[left] if is_l else src[right]
        if is_l:
            left += 1
        else:
            right += 1
        d += 1
        # merge_down
        var is_l2 = not _lt(src[right_rev], src[left_rev])
        dst[d_rev] = src[right_rev] if is_l2 else src[left_rev]
        if is_l2:
            right_rev -= 1
        else:
            left_rev -= 1
        d_rev -= 1
    if length % 2 != 0:
        var left_end = left_rev + 1
        var left_nonempty = left < left_end
        dst[d] = src[left] if left_nonempty else src[right]


def _small_sort_general(mut v: List[UInt64], base: Int, length: Int):
    if length < 2:
        return
    var scratch = List[UInt64](length=length + 16, fill=0)
    var len_div_2 = length // 2
    var presorted = 1
    if length >= 8:
        _sort4_stable(v, base, scratch, 0)
        _sort4_stable(v, base + len_div_2, scratch, len_div_2)
        presorted = 4
    else:
        scratch[0] = v[base]
        scratch[len_div_2] = v[base + len_div_2]
    for k in range(2):
        var offset = 0 if k == 0 else len_div_2
        var desired = len_div_2 if k == 0 else length - len_div_2
        for i in range(presorted, desired):
            scratch[offset + i] = v[base + offset + i]
            _insert_tail(scratch, offset, offset + i)
    _bidirectional_merge(scratch, length, v, base)


def _sift_down(mut v: List[UInt64], base: Int, length: Int, start: Int):
    var node = start
    while True:
        var child = 2 * node + 1
        if child >= length:
            break
        if child + 1 < length:
            if _lt(v[base + child], v[base + child + 1]):
                child += 1
        if not _lt(v[base + node], v[base + child]):
            break
        var t = v[base + node]
        v[base + node] = v[base + child]
        v[base + child] = t
        node = child


def _heapsort(mut v: List[UInt64], base: Int, length: Int):
    var i = length + length // 2
    while i > 0:
        i -= 1
        var sift_idx = 0
        if i >= length:
            sift_idx = i - length
        else:
            var t = v[base]
            v[base] = v[base + i]
            v[base + i] = t
        _sift_down(v, base, min(i, length), sift_idx)


def _median3(v: List[UInt64], a: Int, b: Int, c: Int) -> Int:
    var x = _lt(v[a], v[b])
    var y = _lt(v[a], v[c])
    if x == y:
        var z = _lt(v[b], v[c])
        return c if (z != x) else b
    return a


def _median3_rec(v: List[UInt64], a0: Int, b0: Int, c0: Int, n: Int) -> Int:
    var a = a0
    var b = b0
    var c = c0
    if n * 8 >= 64:
        var n8 = n // 8
        a = _median3_rec(v, a, a + n8 * 4, a + n8 * 7, n8)
        b = _median3_rec(v, b, b + n8 * 4, b + n8 * 7, n8)
        c = _median3_rec(v, c, c + n8 * 4, c + n8 * 7, n8)
    return _median3(v, a, b, c)


def _choose_pivot(v: List[UInt64], base: Int, length: Int) -> Int:
    var len_div_8 = length // 8
    var a = base
    var b = base + len_div_8 * 4
    var c = base + len_div_8 * 7
    if length < 64:
        return _median3(v, a, b, c) - base
    return _median3_rec(v, a, b, c, len_div_8) - base


def _partition(mut v: List[UInt64], base: Int, length: Int, pivot_pos: Int, equal_mode: Bool) -> Int:
    """Branchless cyclic Lomuto partition. `equal_mode` uses `!is_less(pivot, x)` as the predicate."""
    if length == 0:
        return 0
    var t = v[base]
    v[base] = v[base + pivot_pos]
    v[base + pivot_pos] = t
    var pivot = v[base]
    var b = base + 1
    var n = length - 1
    var num_lt = 0
    if n > 0:
        var gap_value = v[b]
        var gap_pos = b
        var right = b + 1
        var end = b + n
        while right < end:
            var rv = v[right]
            var is_lt = (not _lt(pivot, rv)) if equal_mode else _lt(rv, pivot)
            var left = b + num_lt
            v[gap_pos] = v[left]
            v[left] = v[right]
            gap_pos = right
            if is_lt:
                num_lt += 1
            right += 1
        var is_lt2 = (not _lt(pivot, gap_value)) if equal_mode else _lt(gap_value, pivot)
        var left2 = b + num_lt
        v[gap_pos] = v[left2]
        v[left2] = gap_value
        if is_lt2:
            num_lt += 1
    var t2 = v[base]
    v[base] = v[base + num_lt]
    v[base + num_lt] = t2
    return num_lt


def _quicksort(mut v: List[UInt64], base0: Int, length0: Int, has_ancestor0: Bool, ancestor0: UInt64, limit0: Int):
    var base = base0
    var length = length0
    var has_ancestor = has_ancestor0
    var ancestor = ancestor0
    var limit = limit0
    while True:
        if length <= 32:
            _small_sort_general(v, base, length)
            return
        if limit == 0:
            _heapsort(v, base, length)
            return
        limit -= 1
        var pivot_pos = _choose_pivot(v, base, length)
        if has_ancestor:
            if not _lt(ancestor, v[base + pivot_pos]):
                var num_lt = _partition(v, base, length, pivot_pos, True)
                base += num_lt + 1
                length -= num_lt + 1
                has_ancestor = False
                continue
        var num_lt2 = _partition(v, base, length, pivot_pos, False)
        var pivot_val = v[base + num_lt2]
        _quicksort(v, base, num_lt2, has_ancestor, ancestor, limit)
        base += num_lt2 + 1
        length -= num_lt2 + 1
        has_ancestor = True
        ancestor = pivot_val


def _ilog2(x: Int) -> Int:
    var r = 0
    var y = x
    while y > 1:
        y >>= 1
        r += 1
    return r


def sort_unstable_by_key32(mut v: List[UInt64]):
    """`slice::sort_unstable_by_key` where each item is `(key << 32) | payload` and only `key` is compared."""
    var length = len(v)
    if length < 2:
        return
    if length <= 20:
        _insertion_sort_shift_left(v, 0, length, 1)
        return
    # find_existing_run
    var run_len = 2
    var strictly_descending = _lt(v[1], v[0])
    if strictly_descending:
        while run_len < length and _lt(v[run_len], v[run_len - 1]):
            run_len += 1
    else:
        while run_len < length and not _lt(v[run_len], v[run_len - 1]):
            run_len += 1
    if run_len == length:
        if strictly_descending:
            var i = 0
            var j = length - 1
            while i < j:
                var t = v[i]
                v[i] = v[j]
                v[j] = t
                i += 1
                j -= 1
        return
    var limit = 2 * _ilog2(length | 1)
    _quicksort(v, 0, length, False, 0, limit)
