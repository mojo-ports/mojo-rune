# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/normalize.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UAX #15 canonical normalization (NFD + NFC) and `Canonical_Combining_Class`.

The Rust version works on `&str` with ASCII/SWAR fast paths and returns `Cow`. This port runs the
general algorithm on code point lists; `to_nfc`/`to_nfd` return a `Normalized` whose `borrowed`
flag is `True` exactly when the input was already normalized (Rust: `Cow::Borrowed`).
"""
from rune_unicode.word import SWAR_HI, load_le64
from rune_unicode.tables import (
    CCC_RANGES,
    N_CCC_RANGES,
    COMP_BMP_KEYS,
    COMP_BMP_VALS,
    COMP_SUPP,
    N_COMP_BMP_KEYS,
    N_COMP_SUPP,
    DECOMP_CJK_BMP,
    DECOMP_CJK_SUPP,
    DECOMP_BMP1_KEYS,
    DECOMP_BMP1_VALS,
    DECOMP_SUPP1,
    DECOMP_BMP2_KEYS,
    DECOMP_BMP2_VALS,
    DECOMP_SUPP2,
    N_DECOMP_BMP1_KEYS,
    N_DECOMP_SUPP1,
    N_DECOMP_BMP2_KEYS,
    N_DECOMP_SUPP2,
)
from rune_unicode.tabread import rd, bsearch, partition_point_le
from rune_unicode.utf8 import char_from_u32, decode_all, encode_all

comptime CJK_BMP_START: UInt32 = 0xF900
comptime CJK_BMP_END: UInt32 = 0xFAD9
comptime CJK_SUPP_START: UInt32 = 0x2F800
comptime CJK_SUPP_END: UInt32 = 0x2FA1D

comptime HANGUL_S_BASE: UInt32 = 0xAC00
comptime HANGUL_L_BASE: UInt32 = 0x1100
comptime HANGUL_V_BASE: UInt32 = 0x1161
comptime HANGUL_T_BASE: UInt32 = 0x11A7
comptime HANGUL_L_COUNT: UInt32 = 19
comptime HANGUL_V_COUNT: UInt32 = 21
comptime HANGUL_T_COUNT: UInt32 = 28
comptime HANGUL_N_COUNT: UInt32 = HANGUL_V_COUNT * HANGUL_T_COUNT
comptime HANGUL_S_COUNT: UInt32 = HANGUL_L_COUNT * HANGUL_N_COUNT


union Decomposed(Copyable):
    """Result of a single non-recursive canonical decomposition step."""

    case Singleton(UInt32)
    case Expansion(UInt32, UInt32)


@fieldwise_init
struct Normalized(Copyable):
    """`Cow<str>`: `borrowed` is `True` when `text` equals the input."""

    var borrowed: Bool
    var text: String


def _scalar(cp: UInt32) -> UInt32:
    var c = char_from_u32(cp)
    if c:
        return c.value()
    return 0xFFFD


def canonical_combining_class(cp: UInt32) -> UInt8:
    """The UAX #15 `Canonical_Combining_Class` (0..=255) for `cp`."""
    if cp < 0x0300:
        return 0
    var t = CCC_RANGES.as_bytes()
    var pos = partition_point_le(t, N_CCC_RANGES, 4, UInt64(cp), 0x001F_FFFF)
    if pos == 0:
        return 0
    var entry = rd(t, pos - 1, 4)
    var lo = entry & 0x001F_FFFF
    var len_m1 = (entry >> 21) & 0x7
    if UInt64(cp) <= lo + len_m1:
        return UInt8(entry >> 24)
    return 0


def _lookup_supp1(cp: UInt32) -> Optional[UInt32]:
    var t = DECOMP_SUPP1.as_bytes()
    var i = bsearch(t, N_DECOMP_SUPP1, 8, UInt64(cp), 0, 0x1F_FFFF)
    if i < 0:
        return Optional[UInt32]()
    return Optional[UInt32](_scalar(UInt32((rd(t, i, 8) >> 21) & 0x1F_FFFF)))


def _decompose_non_hangul(ch: UInt32) -> Decomposed:
    var cp = ch
    if cp >= CJK_BMP_START and cp <= CJK_BMP_END:
        var mapped = rd(DECOMP_CJK_BMP.as_bytes(), Int(cp - CJK_BMP_START), 2)
        if mapped != 0:
            return Decomposed.Singleton(_scalar(UInt32(mapped)))
        var s1 = _lookup_supp1(cp)
        if s1:
            return Decomposed.Singleton(s1.value())
        return Decomposed.Singleton(ch)
    if cp >= CJK_SUPP_START and cp <= CJK_SUPP_END:
        var o = Int((cp - CJK_SUPP_START) * 3)
        var t = DECOMP_CJK_SUPP.as_bytes()
        var mapped = rd(t, o, 1) | (rd(t, o + 1, 1) << 8) | (rd(t, o + 2, 1) << 16)
        if mapped != 0:
            return Decomposed.Singleton(_scalar(UInt32(mapped)))
        return Decomposed.Singleton(ch)
    if cp < 0x10000:
        var key = UInt64(cp)
        var i = bsearch(DECOMP_BMP2_KEYS.as_bytes(), N_DECOMP_BMP2_KEYS, 2, key, 0, 0xFFFF)
        if i >= 0:
            var v = UInt32(rd(DECOMP_BMP2_VALS.as_bytes(), i, 4))
            return Decomposed.Expansion(_scalar(v & 0xFFFF), _scalar(v >> 16))
        var j = bsearch(DECOMP_BMP1_KEYS.as_bytes(), N_DECOMP_BMP1_KEYS, 2, key, 0, 0xFFFF)
        if j >= 0:
            return Decomposed.Singleton(_scalar(UInt32(rd(DECOMP_BMP1_VALS.as_bytes(), j, 2))))
        return Decomposed.Singleton(ch)
    var t2 = DECOMP_SUPP2.as_bytes()
    var k = bsearch(t2, N_DECOMP_SUPP2, 8, UInt64(cp), 0, 0x1F_FFFF)
    if k >= 0:
        var e = rd(t2, k, 8)
        return Decomposed.Expansion(
            _scalar(UInt32((e >> 21) & 0x1F_FFFF)), _scalar(UInt32((e >> 42) & 0x1F_FFFF))
        )
    var s1 = _lookup_supp1(cp)
    if s1:
        return Decomposed.Singleton(s1.value())
    return Decomposed.Singleton(ch)


def decompose_canonical_one(ch: UInt32) -> Decomposed:
    """One non-recursive canonical decomposition step (including Hangul)."""
    var cp = ch
    if cp < 0x00C0:
        return Decomposed.Singleton(ch)
    var s_idx = cp - HANGUL_S_BASE
    if s_idx < HANGUL_S_COUNT:
        var t = s_idx % HANGUL_T_COUNT
        if t == 0:
            var l = s_idx // HANGUL_N_COUNT
            var v = (s_idx % HANGUL_N_COUNT) // HANGUL_T_COUNT
            return Decomposed.Expansion(_scalar(HANGUL_L_BASE + l), _scalar(HANGUL_V_BASE + v))
        return Decomposed.Expansion(_scalar(cp - t), _scalar(HANGUL_T_BASE + t))
    return _decompose_non_hangul(ch)


def compose_canonical(starter: UInt32, combining: UInt32) -> Optional[UInt32]:
    """Canonical pairwise composition (including Hangul), honoring `Full_Composition_Exclusion`."""
    var b = combining
    if b < 0x0300:
        return Optional[UInt32]()
    var a = starter
    var v = b - HANGUL_V_BASE
    if v < HANGUL_V_COUNT:
        var l = a - HANGUL_L_BASE
        if l < HANGUL_L_COUNT:
            return char_from_u32(HANGUL_S_BASE + l * HANGUL_N_COUNT + v * HANGUL_T_COUNT)
        return Optional[UInt32]()
    var t = b - (HANGUL_T_BASE + 1)
    if t < HANGUL_T_COUNT - 1:
        var s = a - HANGUL_S_BASE
        if s < HANGUL_S_COUNT and s % HANGUL_T_COUNT == 0:
            return char_from_u32(a + t + 1)
        return Optional[UInt32]()
    if a < 0x10000 and b < 0x10000:
        var key = (UInt64(a) << 16) | UInt64(b)
        var i = bsearch(COMP_BMP_KEYS.as_bytes(), N_COMP_BMP_KEYS, 4, key, 0, 0xFFFF_FFFF)
        if i < 0:
            return Optional[UInt32]()
        return char_from_u32(UInt32(rd(COMP_BMP_VALS.as_bytes(), i, 2)))
    var key2 = (UInt64(a) << 21) | UInt64(b)
    var tt = COMP_SUPP.as_bytes()
    var i2 = bsearch(tt, N_COMP_SUPP, 8, key2, 21, 0xFFFF_FFFF_FFFF)
    if i2 < 0:
        return Optional[UInt32]()
    return char_from_u32(UInt32(rd(tt, i2, 8) & 0x1F_FFFF))


def expand_recursive(ch: UInt32) -> List[UInt32]:
    """Recursively expands `ch` (max canonical expansion in Unicode is 4)."""
    var buf = List[UInt32]()
    var stack = List[UInt32]()
    stack.append(ch)
    while len(stack) > 0:
        var cur = stack.pop()
        match decompose_canonical_one(cur):
            case Decomposed.Singleton(m):
                if m == cur:
                    buf.append(cur)
                else:
                    stack.append(m)
            case Decomposed.Expansion(a, b):
                stack.append(b)
                stack.append(a)
    return buf^


# ---------------------------------------------------------------------------------------------
# Combining-mark runs: entries are packed as `(ccc << 24) | scalar`.


struct MarkRun(Copyable):
    var items: List[UInt32]
    var sorted: Bool
    var last_ccc: UInt8

    def __init__(out self):
        self.items = List[UInt32]()
        self.sorted = True
        self.last_ccc = 0

    def push(mut self, ch: UInt32, ccc: UInt8):
        if ccc < self.last_ccc:
            self.sorted = False
        self.last_ccc = ccc
        self.items.append((UInt32(ccc) << 24) | ch)

    def is_empty(self) -> Bool:
        return len(self.items) == 0

    def sort(mut self):
        """Stable sort by ccc (insertion sort for short runs, counting sort for long ones)."""
        if self.sorted:
            return
        var n = len(self.items)
        if n <= 32:
            for i in range(1, n):
                var item = self.items[i]
                var j = i
                while j > 0 and (self.items[j - 1] >> 24) > (item >> 24):
                    self.items[j] = self.items[j - 1]
                    j -= 1
                self.items[j] = item
        else:
            var counts = List[Int](length=256, fill=0)
            for i in range(n):
                counts[Int(self.items[i] >> 24)] += 1
            var offsets = List[Int](length=256, fill=0)
            var total = 0
            for b in range(256):
                offsets[b] = total
                total += counts[b]
            var tmp = List[UInt32](length=n, fill=0)
            for i in range(n):
                var item = self.items[i]
                var b = Int(item >> 24)
                tmp[offsets[b]] = item
                offsets[b] += 1
            self.items = tmp^
        self.sorted = True

    def clear(mut self):
        self.items.clear()
        self.sorted = True
        self.last_ccc = 0

    def flush(mut self, mut out: List[UInt32]):
        if self.is_empty():
            return
        self.sort()
        for i in range(len(self.items)):
            out.append(self.items[i] & 0x1F_FFFF)
        self.clear()


def _compose_marks(mut starter: UInt32, mut marks: List[UInt32]) -> Int:
    """Stably composes canonical-ordered `marks` into `starter` in place; returns the count of
    uncomposed trailing marks retained in `marks[..write]`."""
    var write = 0
    var last_ccc: UInt32 = 0
    for read in range(len(marks)):
        var item = marks[read]
        var ch = item & 0x1F_FFFF
        var ccc = item >> 24
        if last_ccc == 0 or last_ccc < ccc:
            var composed = compose_canonical(starter, ch)
            if composed:
                starter = composed.value()
                continue
        marks[write] = item
        write += 1
        last_ccc = ccc
    return write


struct NfcCluster(Copyable):
    var starter: Optional[UInt32]
    var marks: MarkRun

    def __init__(out self, starter: Optional[UInt32]):
        self.starter = starter
        self.marks = MarkRun()

    def push_piece(mut self, piece: UInt32, mut sink: List[UInt32]) -> Bool:
        """Feeds one decomposed scalar; `True` when `piece` is a starter that flushed any prior
        cluster without composing into it."""
        var ccc = canonical_combining_class(piece)
        if ccc == 0:
            return self.push_starter(piece, sink)
        self.marks.push(piece, ccc)
        return False

    def drain_marks(mut self, mut sink: List[UInt32]):
        self.marks.sort()
        if self.starter:
            var starter = self.starter.value()
            self.starter = Optional[UInt32]()
            var write = _compose_marks(starter, self.marks.items)
            if write == 0:
                self.starter = Optional[UInt32](starter)
            else:
                sink.append(starter)
                for i in range(write):
                    sink.append(self.marks.items[i] & 0x1F_FFFF)
        else:
            for i in range(len(self.marks.items)):
                sink.append(self.marks.items[i] & 0x1F_FFFF)
        self.marks.clear()

    def push_starter(mut self, ch: UInt32, mut sink: List[UInt32]) -> Bool:
        if not self.marks.is_empty():
            self.drain_marks(sink)
        if self.starter:
            var starter = self.starter.value()
            var composed = compose_canonical(starter, ch)
            if composed:
                self.starter = composed
                return False
            sink.append(starter)
        self.starter = Optional[UInt32](ch)
        return True

    def flush(mut self, mut sink: List[UInt32]):
        if not self.marks.is_empty():
            self.drain_marks(sink)
        if self.starter:
            sink.append(self.starter.value())
            self.starter = Optional[UInt32]()


def nfd_scalars(input: List[UInt32]) -> List[UInt32]:
    var out = List[UInt32]()
    var marks = MarkRun()
    for i in range(len(input)):
        var ch = input[i]
        if ch < 0x00C0:
            marks.flush(out)
            out.append(ch)
            continue
        var buf = expand_recursive(ch)
        for k in range(len(buf)):
            var piece = buf[k]
            var ccc = canonical_combining_class(piece)
            if ccc == 0:
                marks.flush(out)
                out.append(piece)
            else:
                marks.push(piece, ccc)
    marks.flush(out)
    return out^


def nfc_scalars(input: List[UInt32]) -> List[UInt32]:
    var out = List[UInt32]()
    var trivial = True
    for i in range(len(input)):
        if input[i] >= 0x0300:
            trivial = False
            break
    if trivial:
        return input.copy()
    var cluster = NfcCluster(Optional[UInt32]())
    for i in range(len(input)):
        var ch = input[i]
        if ch < 0x80:
            # ASCII never decomposes and is always a starter.
            _ = cluster.push_piece(ch, out)
            continue
        var buf = expand_recursive(ch)
        for k in range(len(buf)):
            _ = cluster.push_piece(buf[k], out)
    cluster.flush(out)
    return out^


def decompose_nfd_general(input: String, mut out: String):
    """Clears `out` and writes the NFD form of `input`."""
    out = encode_all(nfd_scalars(decode_all(input)))


def normalize_nfc_general(input: String, mut out: String):
    """Clears `out` and writes the NFC form of `input`."""
    out = encode_all(nfc_scalars(decode_all(input)))


def to_nfd_general(input: String) -> Normalized:
    var cps = decode_all(input)
    var res = nfd_scalars(cps)
    if res == cps:
        return Normalized(True, input)
    return Normalized(False, encode_all(res))


def to_nfc_general(input: String) -> Normalized:
    var cps = decode_all(input)
    var res = nfc_scalars(cps)
    if res == cps:
        return Normalized(True, input)
    return Normalized(False, encode_all(res))


def ascii_prefix_len[o: ImmOrigin](b: Span[UInt8, o], start: Int = 0) -> Int:
    """Length of the longest ASCII (`< 0x80`) prefix of `b[start:]`."""
    var n = len(b)
    var i = start
    while i + 8 <= n:
        if (load_le64(b, i) & SWAR_HI) != 0:
            break
        i += 8
    while i < n and b[i] < 0x80:
        i += 1
    return i - start


def is_trivial_nfc[o: ImmOrigin](b: Span[UInt8, o], ascii_end: Int) -> Bool:
    """All-ASCII, or every byte after the ASCII prefix is below 0xCC (no combining mark lead)."""
    if ascii_end == len(b):
        return True
    for i in range(ascii_end, len(b)):
        if b[i] >= 0xCC:
            return False
    return True


def to_nfc(input: String) -> Normalized:
    var b = input.as_bytes()
    if is_trivial_nfc(b, ascii_prefix_len(b)):
        return Normalized(True, input)
    return to_nfc_general(input)


def normalize_nfc(input: String, mut out: String):
    var b = input.as_bytes()
    if is_trivial_nfc(b, ascii_prefix_len(b)):
        out = input
        return
    normalize_nfc_general(input, out)


def decompose_nfd(input: String, mut out: String):
    var b = input.as_bytes()
    if ascii_prefix_len(b) == len(b):
        out = input
        return
    decompose_nfd_general(input, out)


def to_nfd(input: String) -> Normalized:
    var b = input.as_bytes()
    if ascii_prefix_len(b) == len(b):
        return Normalized(True, input)
    return to_nfd_general(input)
