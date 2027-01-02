# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/long_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Long-text range model for text fields past Rune's 64 KiB text-run limit (part 84.5).

Stores 64 KiB byte/UTF-16/USV/newline checkpoints so queries on multi-megabyte documents run in
bounded time without allocating per-character `Role.TextRun` sub-trees.

Deviations from the Rust form:
- `Text` owns a `String` (Rust `Text<'a>(&'a str)`); methods read it and never copy it.
  `Text.clamp` and every offset are byte offsets (`Int`); the Rust `usize::MAX` is `Int.max`.
- The thread-local four-slot checkpoint ring is a process `Global` (`_CheckpointRing`) cleared by
  `register_checkpoint_rest_hook`, registered by the host on its `RestHooks` (no lazy one-shot
  registration, no RefCell borrow-skip).
- Rust closures `with_checkpoints_total(s, key, |marks, total| ..)` become `checkpoints(s, key)`
  returning a `Checkpoints` value with `marks` and `total`.
- `long_text(node)` returns `Optional[LongText]` (text and selection). `Text.0` is `Text.s`.
- The iterator helpers (`match_indices().nth`, `char_indices().rev()`) are byte loops; `str::is_ascii`
  fast paths are dropped because the byte scan is already linear.
- Rust `is_whitespace` is Unicode White_Space; `is_ws` lists the same code points.
"""
from std.collections import Optional

from rune_a11y.long_text.drawn import (
    DrawnLine,
    DrawnState,
    bands,
    line_is_hard_end,
    visual_lines,
)
from rune_a11y.model.mod import NodeId
from rune_a11y.model.props import class_name as node_class_name
from rune_a11y.model.props import text_selection as node_text_selection
from rune_a11y.model.props import value as node_value
from rune_a11y.roles import TextPosition, TextSelection
from rune_a11y.text.node import is_password_input, is_text_input, supports_text_ranges
from rune_a11y.tree.node_ref import NodeRef
from rune_core.rest_hooks import RestHooks
from rune_thread.global_state import Global

comptime LINES_BOX_CLASS = "\x1frune-lines"
comptime LINE_CLASS = "\x1frune-line"
comptime CHECKPOINT_STRIDE = 65536
comptime CHECKPOINT_SLOTS = 4


enum Unit(Copyable, ImplicitlyCopyable, Equatable):
    """Granularity unit for long-text navigation and range queries."""

    case Character
    case Word
    case Line
    case Paragraph
    case Document


@fieldwise_init
struct Mark(Copyable, ImplicitlyCopyable, Movable):
    var byte: Int
    var utf16: Int
    var usv: Int
    var newlines: Int


struct Checkpoints(Copyable, Movable):
    var marks: List[Mark]
    var total: Optional[Int]

    def __init__(out self, var marks: List[Mark], total: Optional[Int]):
        self.marks = marks^
        self.total = total


# ---------------------------------------------------------------- UTF-8 helpers


def floor_char_boundary(s: String, i: Int) -> Int:
    """`str::floor_char_boundary`: the largest boundary `<= i` (`i` clamped to the length)."""
    var b = s.as_bytes()
    var n = len(b)
    var k = i if i < n else n
    while k > 0 and k < n and (Int(b[k]) & 0xC0) == 0x80:
        k -= 1
    return k


def is_ws(cp: Int) -> Bool:
    """Unicode White_Space, as `char::is_whitespace`."""
    return (
        (cp >= 9 and cp <= 13)
        or cp == 32
        or cp == 0x85
        or cp == 0xA0
        or cp == 0x1680
        or (cp >= 0x2000 and cp <= 0x200A)
        or cp == 0x2028
        or cp == 0x2029
        or cp == 0x202F
        or cp == 0x205F
        or cp == 0x3000
    )


def char_len_at(s: String, i: Int) -> Int:
    """UTF-8 length of the char whose lead byte is at `i`."""
    var lead = Int(s.as_bytes()[i])
    if lead < 0x80:
        return 1
    if lead < 0xE0:
        return 2
    if lead < 0xF0:
        return 3
    return 4


def decode_at(s: String, i: Int) -> Int:
    """Code point of the char starting at boundary `i` (`i < len`)."""
    var b = s.as_bytes()
    var lead = Int(b[i])
    if lead < 0x80:
        return lead
    if lead < 0xE0:
        return ((lead & 0x1F) << 6) | (Int(b[i + 1]) & 0x3F)
    if lead < 0xF0:
        return ((lead & 0x0F) << 12) | ((Int(b[i + 1]) & 0x3F) << 6) | (Int(b[i + 2]) & 0x3F)
    return (
        ((lead & 0x07) << 18)
        | ((Int(b[i + 1]) & 0x3F) << 12)
        | ((Int(b[i + 2]) & 0x3F) << 6)
        | (Int(b[i + 3]) & 0x3F)
    )


def prev_char_start(s: String, i: Int) -> Int:
    """Start of the char that ends at boundary `i` (`i > 0`)."""
    var b = s.as_bytes()
    var k = i - 1
    while k > 0 and (Int(b[k]) & 0xC0) == 0x80:
        k -= 1
    return k


def scan_counts(s: String, a: Int, b: Int) -> Tuple[Int, Int, Int]:
    """`(usv, utf16, newlines)` of bytes `a..b` (chars are counted by their lead byte)."""
    var bytes = s.as_bytes()
    var usv = 0
    var utf16 = 0
    var nl = 0
    var k = a
    while k < b:
        var c = Int(bytes[k])
        if c < 0x80:
            usv += 1
            utf16 += 1
            if c == 10:
                nl += 1
        elif (c & 0xC0) != 0x80:
            usv += 1
            utf16 += 2 if c >= 0xF0 else 1
        k += 1
    return (usv, utf16, nl)


def utf16_len_range(s: String, a: Int, b: Int) -> Int:
    return scan_counts(s, a, b)[1]


def usv_len_range(s: String, a: Int, b: Int) -> Int:
    return scan_counts(s, a, b)[0]


def count_newlines_range(s: String, a: Int, b: Int) -> Int:
    return scan_counts(s, a, b)[2]


def _on_boundary(s: String, i: Int) -> Bool:
    var n = s.byte_length()
    if i < 0 or i > n:
        return False
    if i == n:
        return True
    return (Int(s.as_bytes()[i]) & 0xC0) != 0x80


# ---------------------------------------------------------------- checkpoints


# ---------------------------------------------------------------- checkpoint ring
#
# Upstream keeps a thread-local four-slot ring of checkpoints keyed by content key, with a rest hook
# that clears it. The Mojo port keeps one process-wide ring in a `Global` (rune_thread rule G1:
# touch it on the main thread first) and exposes `register_checkpoint_rest_hook` for the host's
# `RestHooks`. Upstream's RefCell borrow-skip is not modelled: there is no borrow state in Mojo.


comptime CHECKPOINT_EDGE = 16
comptime _CHECKPOINT_RING_NAME = "rune_a11y.long_text.checkpoints"


struct CheckpointSlot(Copyable, Movable):
    var occupied: Bool
    var content_key: UInt64
    var length: Int
    var edge: List[UInt8]
    var total_usv: Int
    var marks: List[Mark]

    def __init__(out self):
        self.occupied = False
        self.content_key = 0
        self.length = 0
        self.edge = List[UInt8]()
        self.total_usv = 0
        self.marks = List[Mark]()

    def __init__(
        out self,
        content_key: UInt64,
        length: Int,
        var edge: List[UInt8],
        total_usv: Int,
        var marks: List[Mark],
    ):
        self.occupied = True
        self.content_key = content_key
        self.length = length
        self.edge = edge^
        self.total_usv = total_usv
        self.marks = marks^


struct CheckpointRing(Defaultable, Movable):
    var slots: List[CheckpointSlot]
    var next: Int

    def __init__(out self):
        self.slots = List[CheckpointSlot]()
        for _ in range(CHECKPOINT_SLOTS):
            self.slots.append(CheckpointSlot())
        self.next = 0

    def occupied_count(self) -> Int:
        var n = 0
        for i in range(len(self.slots)):
            if self.slots[i].occupied:
                n += 1
        return n

    def clear(mut self):
        """Empties every slot and resets the round-robin cursor (upstream `clear_checkpoints`)."""
        for i in range(len(self.slots)):
            self.slots[i] = CheckpointSlot()
        self.next = 0


comptime _CheckpointRing = Global[_CHECKPOINT_RING_NAME, CheckpointRing]


def _clear_checkpoints():
    _CheckpointRing.get()[].clear()


def register_checkpoint_rest_hook(mut hooks: RestHooks):
    """Registers `clear_checkpoints` on the thread rest list (deduped by name, so repeats are safe)."""
    hooks.register_thread_rest_hook("rune_a11y.long_text.checkpoints", _clear_checkpoints)


def checkpoint_slots_occupied() -> Int:
    """Number of filled ring slots (test and diagnostic hook)."""
    return _CheckpointRing.get()[].occupied_count()


def checkpoint_ring_next() -> Int:
    """The ring's round-robin cursor (test and diagnostic hook)."""
    return _CheckpointRing.get()[].next


def _edge_sample(s: String) -> List[UInt8]:
    """First and last `CHECKPOINT_EDGE` bytes (upstream `edge_sample`, for texts past one stride)."""
    var b = s.as_bytes()
    var n = len(b)
    var head = n if n < CHECKPOINT_EDGE else CHECKPOINT_EDGE
    var out = List[UInt8]()
    for i in range(head):
        out.append(b[i])
    for i in range(n - head, n):
        out.append(b[i])
    return out^


def _same_edge(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def checkpoints(s: String, content_key: UInt64) -> Checkpoints:
    """`with_checkpoints_total`: the marks and total USV count (`None` when the text is not indexed:
    key 0 or length at most one stride). Keyed texts past one stride are cached in the ring; a hit
    needs the same key, byte length and edge sample."""
    var n = s.byte_length()
    if content_key == 0 or n <= CHECKPOINT_STRIDE:
        return _scan_checkpoints(s)
    var edge = _edge_sample(s)
    var ring = _CheckpointRing.get()
    for i in range(len(ring[].slots)):
        if (
            ring[].slots[i].occupied
            and ring[].slots[i].content_key == content_key
            and ring[].slots[i].length == n
            and _same_edge(ring[].slots[i].edge, edge)
        ):
            return Checkpoints(ring[].slots[i].marks.copy(), Optional[Int](ring[].slots[i].total_usv))
    var fresh = _scan_checkpoints(s)
    var total = fresh.total.value()
    var idx = ring[].next % CHECKPOINT_SLOTS
    ring[].next += 1
    ring[].slots[idx] = CheckpointSlot(content_key, n, edge^, total, fresh.marks.copy())
    return fresh^


def _scan_checkpoints(s: String) -> Checkpoints:
    """The uncached scan: the marks and the total USV count."""
    var marks = List[Mark]()
    var n = s.byte_length()
    if n <= CHECKPOINT_STRIDE:
        marks.append(Mark(0, 0, 0, 0))
        return Checkpoints(marks^, None)
    var usv = 0
    var utf16 = 0
    var newlines = 0
    var pos = 0
    while pos < n:
        marks.append(Mark(pos, utf16, usv, newlines))
        var target = pos + CHECKPOINT_STRIDE
        if target > n:
            target = n
        var end = floor_char_boundary(s, target)
        var c = scan_counts(s, pos, end)
        usv += c[0]
        utf16 += c[1]
        newlines += c[2]
        pos = end
        if end < target:
            # A multi-byte char started before `target`: consume it (it is never a newline).
            var clen = char_len_at(s, end)
            var c2 = scan_counts(s, end, end + clen)
            usv += c2[0]
            utf16 += c2[1]
            pos = end + clen
    return Checkpoints(marks^, Optional[Int](usv))


def _pp_byte_le(marks: List[Mark], x: Int) -> Int:
    var lo = 0
    var hi = len(marks)
    while lo < hi:
        var mid = (lo + hi) // 2
        if marks[mid].byte <= x:
            lo = mid + 1
        else:
            hi = mid
    return lo


def _pp_utf16_le(marks: List[Mark], x: Int) -> Int:
    var lo = 0
    var hi = len(marks)
    while lo < hi:
        var mid = (lo + hi) // 2
        if marks[mid].utf16 <= x:
            lo = mid + 1
        else:
            hi = mid
    return lo


def _pp_usv_le(marks: List[Mark], x: Int) -> Int:
    var lo = 0
    var hi = len(marks)
    while lo < hi:
        var mid = (lo + hi) // 2
        if marks[mid].usv <= x:
            lo = mid + 1
        else:
            hi = mid
    return lo


def _pp_nl_lt(marks: List[Mark], x: Int) -> Int:
    var lo = 0
    var hi = len(marks)
    while lo < hi:
        var mid = (lo + hi) // 2
        if marks[mid].newlines < x:
            lo = mid + 1
        else:
            hi = mid
    return lo


def _sat_dec(x: Int) -> Int:
    return x - 1 if x > 0 else 0


def count_newlines_between(s: String, a: Int, b: Int, marks: List[Mark]) -> Int:
    if a >= b or b > s.byte_length():
        return 0
    if b - a <= CHECKPOINT_STRIDE or len(marks) <= 1:
        if not (_on_boundary(s, a) and _on_boundary(s, b)):
            return 0
        return count_newlines_range(s, a, b)
    var ma = _sat_dec(_pp_byte_le(marks, a))
    var mb = _sat_dec(_pp_byte_le(marks, b))
    if mb <= ma:
        if not (_on_boundary(s, a) and _on_boundary(s, b)):
            return 0
        return count_newlines_range(s, a, b)
    var head_sub = count_newlines_range(s, marks[ma].byte, a) if marks[ma].byte <= a else 0
    var tail_add = count_newlines_range(s, marks[mb].byte, b) if marks[mb].byte <= b else 0
    var hi = marks[mb].newlines + tail_add
    var lo = marks[ma].newlines + head_sub
    return hi - lo if hi > lo else 0


def count_gap_lines(s: String, cursor: Int, band_start: Int, marks: List[Mark]) -> Int:
    if cursor >= band_start:
        return 0
    var extra = 1
    if s.as_bytes()[band_start - 1] == 10:
        extra = 0
    return count_newlines_between(s, cursor, band_start, marks) + extra


def _nth_newline_in(s: String, a: Int, b: Int, nth: Int) -> Optional[Int]:
    """Position of the `nth` (0-based) newline in `a..b`."""
    var bytes = s.as_bytes()
    var seen = 0
    var k = a
    while k < b:
        if bytes[k] == 10:
            if seen == nth:
                return Optional[Int](k)
            seen += 1
        k += 1
    return None


def nth_newline_after(s: String, frm: Int, limit: Int, nth: Int, marks: List[Mark]) -> Optional[Int]:
    if frm > limit or limit > s.byte_length() or not (_on_boundary(s, frm) and _on_boundary(s, limit)):
        return None
    if limit - frm <= CHECKPOINT_STRIDE or len(marks) <= 1:
        return _nth_newline_in(s, frm, limit, nth)
    var m_from = _sat_dec(_pp_byte_le(marks, frm))
    var base_nl = marks[m_from].newlines + (
        count_newlines_range(s, marks[m_from].byte, frm) if marks[m_from].byte <= frm else 0
    )
    if nth > Int.max - base_nl - 1:
        return None
    var target_nl = base_nl + nth + 1
    var m_hit = _sat_dec(_pp_nl_lt(marks, target_nl))
    var scan_start = marks[m_hit].byte if marks[m_hit].byte > frm else frm
    if scan_start >= limit:
        return None
    var already = 0
    if scan_start != frm:
        already = marks[m_hit].newlines - base_nl if marks[m_hit].newlines > base_nl else 0
    if nth < already:
        return None
    return _nth_newline_in(s, scan_start, limit, nth - already)


# ---------------------------------------------------------------- Text


struct Text(Copyable, Movable):
    """Byte-indexed view of a long text field's value."""

    var s: String

    def __init__(out self, var s: String):
        self.s = s^

    def len(self) -> Int:
        return self.s.byte_length()

    def is_empty(self) -> Bool:
        return self.s.byte_length() == 0

    def clamp(self, i: Int) -> Int:
        """Clamps `i` to the text length and rounds down to a UTF-8 character boundary."""
        return floor_char_boundary(self.s, i)

    def slice(self, a: Int, b: Int) -> String:
        var lo = a if a < b else b
        var hi = b if a < b else a
        var x = self.clamp(lo)
        var y = self.clamp(hi)
        return String(self.s[byte=x:y])

    def line_start(self, i: Int) -> Int:
        var k = self.clamp(i)
        var bytes = self.s.as_bytes()
        while k > 0:
            if bytes[k - 1] == 10:
                return k
            k -= 1
        return 0

    def is_start(self, i: Int, unit: Unit) -> Bool:
        var k = self.clamp(i)
        var n = self.s.byte_length()
        if unit == Unit.Character:
            return True
        if unit == Unit.Word:
            if k == 0:
                return True
            if k >= n:
                return False
            return (not is_ws(decode_at(self.s, k))) and is_ws(decode_at(self.s, prev_char_start(self.s, k)))
        if unit == Unit.Line or unit == Unit.Paragraph:
            return k == 0 or self.s.as_bytes()[k - 1] == 10
        return k == 0

    def is_start_in(self, i: Int, unit: Unit, state: DrawnState) -> Bool:
        var k = self.clamp(i)
        if unit == Unit.Line and len(state.lines) > 0:
            var vlines = visual_lines(state.lines)
            if state.upstream_caret and k == state.caret_byte:
                for v in vlines:
                    if k == v[1] and v[0] < v[1] and not line_is_hard_end(self, v[1]):
                        return False
            for v in vlines:
                if (v[0] <= k and k < v[1]) or (v[0] == k and v[1] == k):
                    return k == v[0]
        return self.is_start(k, unit)

    def start_of(self, i: Int, unit: Unit) -> Int:
        var k = self.clamp(i)
        if self.is_start(k, unit):
            return k
        return self.prev(k, unit)

    def start_of_in(self, i: Int, unit: Unit, state: DrawnState) -> Int:
        var k = self.clamp(i)
        if self.is_start_in(k, unit, state):
            return k
        return self.prev_in(k, unit, state.lines)

    def next(self, i: Int, unit: Unit) -> Int:
        var k = self.clamp(i)
        var n = self.s.byte_length()
        var bytes = self.s.as_bytes()
        if unit == Unit.Character:
            if k >= n:
                return k
            return k + char_len_at(self.s, k)
        if unit == Unit.Word:
            var space = False
            var p = k
            while p < n:
                var cp = decode_at(self.s, p)
                if is_ws(cp):
                    space = True
                elif space:
                    return p
                p += char_len_at(self.s, p)
            return n
        if unit == Unit.Line or unit == Unit.Paragraph:
            var p = k
            while p < n:
                if bytes[p] == 10:
                    return p + 1
                p += 1
            return n
        return n

    def next_in(self, i: Int, unit: Unit, drawn: List[DrawnLine]) -> Int:
        var k = self.clamp(i)
        if unit != Unit.Line or len(drawn) == 0:
            return self.next(k, unit)
        var vlines = visual_lines(drawn)
        for v in vlines:
            if v[0] <= k and k < v[1]:
                return v[1]
        var nl = self.next(k, Unit.Line)
        for v in vlines:
            if v[0] > k and v[0] < nl:
                return v[0]
        return nl

    def prev(self, i: Int, unit: Unit) -> Int:
        var k = self.clamp(i)
        if unit == Unit.Character:
            if k == 0:
                return 0
            return prev_char_start(self.s, k)
        if unit == Unit.Word:
            var word = Optional[Int]()
            var p = k
            while p > 0:
                var st = prev_char_start(self.s, p)
                if not is_ws(decode_at(self.s, st)):
                    word = Optional[Int](st)
                elif word:
                    return word.value()
                p = st
            return 0
        if unit == Unit.Line or unit == Unit.Paragraph:
            if k == 0:
                return 0
            var at = self.line_start(k)
            if at < k:
                return at
            return self.line_start(self.clamp(k - 1))
        return 0

    def prev_in(self, i: Int, unit: Unit, drawn: List[DrawnLine]) -> Int:
        var k = self.clamp(i)
        if unit != Unit.Line or len(drawn) == 0 or k == 0:
            return self.prev(k, unit)
        var vlines = visual_lines(drawn)
        var idx = len(vlines)
        while idx > 0:
            idx -= 1
            if vlines[idx][0] < k and k <= vlines[idx][1]:
                return vlines[idx][0]
        var starts_here = False
        for v in vlines:
            if v[0] == k:
                starts_here = True
        if starts_here:
            idx = len(vlines)
            while idx > 0:
                idx -= 1
                if vlines[idx][1] == k and vlines[idx][0] < k:
                    return vlines[idx][0]
            return self.prev(k, Unit.Line)
        var p = self.prev(k, Unit.Line)
        idx = len(vlines)
        while idx > 0:
            idx -= 1
            if vlines[idx][0] >= p and vlines[idx][0] < k:
                return vlines[idx][0]
        return p

    def step_in(self, i: Int, unit: Unit, count: Int, drawn: List[DrawnLine]) -> Tuple[Int, Int]:
        var k = self.clamp(i)
        if count == 0:
            return (k, 0)
        var moved = 0
        var steps = count if count > 0 else -count
        for _ in range(steps):
            if (count > 0 and k == self.len()) or (count < 0 and k == 0):
                break
            var next_i = self.next_in(k, unit, drawn) if count > 0 else self.prev_in(k, unit, drawn)
            if next_i == k:
                break
            k = next_i
            moved += 1
        return (k, -moved if count < 0 else moved)

    def range_at_offset(self, at: Int, unit: Unit, state: DrawnState) -> Tuple[Int, Int]:
        """Byte range `(start, end)` of the `unit` containing byte offset `at`."""
        var a = self.clamp(at)
        var start = self.start_of_in(a, unit, state)
        var end = self.next_in(start, unit, state.lines)
        return (start, end)

    def line_of_in(self, i: Int, state: DrawnState) -> Int:
        """Zero-based line holding byte `i`, counting drawn wrapped lines visually."""
        var k = self.clamp(i)
        ref s = self.s
        var vlines = visual_lines(state.lines)
        var bs = bands(vlines)
        var marks = checkpoints(s, state.content_key).marks.copy()
        if len(bs) == 0:
            return count_newlines_between(s, 0, k, marks)
        var lines = 0
        var cursor = 0
        for b in bs:
            if k < b.start:
                return lines + count_newlines_between(s, cursor, k, marks)
            lines += count_gap_lines(s, cursor, b.start, marks)
            var last = vlines[b.first + b.count - 1]
            var has_trailing_empty = last[0] == b.end and last[1] == b.end
            var in_band_at_end = (
                k == b.end
                and b.end == s.byte_length()
                and (has_trailing_empty or not line_is_hard_end(self, b.end))
            )
            if (
                k < b.end
                or in_band_at_end
                or (
                    state.upstream_caret
                    and k == state.caret_byte
                    and k == b.end
                    and b.start < b.end
                    and not line_is_hard_end(self, b.end)
                )
            ):
                if state.upstream_caret and k == state.caret_byte:
                    for sub in range(b.count):
                        var v = vlines[b.first + sub]
                        if k == v[1] and v[0] < v[1] and not line_is_hard_end(self, v[1]):
                            return lines + sub
                var sub = 0
                var q = b.count
                while q > 0:
                    q -= 1
                    if vlines[b.first + q][0] <= k:
                        sub = q
                        break
                return lines + sub
            lines += b.count
            cursor = b.end
        return lines + count_newlines_between(s, cursor, k, marks)

    def line_in(self, n: Int, state: DrawnState) -> Optional[Tuple[Int, Int]]:
        """Byte span `(start, end)` of visual line `n`."""
        ref s = self.s
        var slen = s.byte_length()
        var vlines = visual_lines(state.lines)
        var bs = bands(vlines)
        var marks = checkpoints(s, state.content_key).marks.copy()
        if len(bs) == 0:
            var start = 0
            if n != 0:
                var p = nth_newline_after(s, 0, slen, n - 1, marks)
                if not p:
                    return None
                start = p.value() + 1
            return Optional[Tuple[Int, Int]]((start, self.next(start, Unit.Line)))
        var rem = n
        var cursor = 0
        for b in bs:
            var gap_lines = count_gap_lines(s, cursor, b.start, marks)
            if rem < gap_lines:
                var start = cursor
                if rem != 0:
                    var p = nth_newline_after(s, cursor, b.start, rem - 1, marks)
                    if not p:
                        return None
                    start = p.value() + 1
                var e = self.next(start, Unit.Line)
                if e > b.start:
                    e = b.start
                return Optional[Tuple[Int, Int]]((start, e))
            rem -= gap_lines
            if rem < b.count:
                return Optional[Tuple[Int, Int]](vlines[b.first + rem])
            rem -= b.count
            cursor = b.end
        var drawn_has_end_empty = False
        if len(vlines) > 0:
            var lv = vlines[len(vlines) - 1]
            drawn_has_end_empty = lv[0] == slen and lv[1] == slen
        if cursor >= slen:
            if (not drawn_has_end_empty) and line_is_hard_end(self, slen) and rem == 0:
                return Optional[Tuple[Int, Int]]((slen, slen))
            return None
        var start = cursor
        if rem != 0:
            var p = nth_newline_after(s, cursor, slen, rem - 1, marks)
            if not p:
                return None
            start = p.value() + 1
        return Optional[Tuple[Int, Int]]((start, self.next(start, Unit.Line)))

    def utf16_with(self, i: Int, key: UInt64) -> Int:
        var k = self.clamp(i)
        var marks = checkpoints(self.s, key).marks.copy()
        var idx = _sat_dec(_pp_byte_le(marks, k))
        var m = marks[idx]
        return m.utf16 + (utf16_len_range(self.s, m.byte, k) if m.byte <= k else 0)

    def utf16(self, i: Int) -> Int:
        return self.utf16_with(i, 0)

    def utf16_span_with(self, a: Int, b: Int, key: UInt64) -> Tuple[Int, Int]:
        var lo = self.clamp(a if a < b else b)
        var hi = self.clamp(b if a < b else a)
        var start = self.utf16_with(lo, key)
        var ln: Int
        if hi - lo <= CHECKPOINT_STRIDE:
            ln = utf16_len_range(self.s, lo, hi)
        else:
            var e = self.utf16_with(hi, key)
            ln = e - start if e > start else 0
        return (start, ln)

    def utf16_span(self, a: Int, b: Int) -> Tuple[Int, Int]:
        return self.utf16_span_with(a, b, 0)

    def from_utf16_with(self, units: Int, key: UInt64) -> Int:
        var marks = checkpoints(self.s, key).marks.copy()
        var idx = _sat_dec(_pp_utf16_le(marks, units))
        var m = marks[idx]
        var seen = m.utf16
        var n = self.s.byte_length()
        var p = m.byte
        while p < n:
            if seen >= units:
                return p
            var clen = char_len_at(self.s, p)
            seen += 2 if clen == 4 else 1
            p += clen
        return n

    def from_utf16(self, units: Int) -> Int:
        return self.from_utf16_with(units, 0)

    def usv_count_with(self, key: UInt64) -> Int:
        var cp = checkpoints(self.s, key)
        if cp.total:
            return cp.total.value()
        return usv_len_range(self.s, 0, self.s.byte_length())

    def usv_with(self, i: Int, key: UInt64) -> Int:
        var k = self.clamp(i)
        if k == 0:
            return 0
        var cp = checkpoints(self.s, key)
        if k == self.s.byte_length() and cp.total:
            return cp.total.value()
        var idx = _sat_dec(_pp_byte_le(cp.marks, k))
        var m = cp.marks[idx]
        return m.usv + (usv_len_range(self.s, m.byte, k) if m.byte <= k else 0)

    def usv(self, i: Int) -> Int:
        return self.usv_with(i, 0)

    def usv_span_with(self, a: Int, b: Int, key: UInt64) -> Tuple[Int, Int]:
        var lo = self.clamp(a if a < b else b)
        var hi = self.clamp(b if a < b else a)
        var start = self.usv_with(lo, key)
        var ln: Int
        if hi - lo <= CHECKPOINT_STRIDE:
            ln = usv_len_range(self.s, lo, hi)
        else:
            var e = self.usv_with(hi, key)
            ln = e - start if e > start else 0
        return (start, ln)

    def usv_span(self, a: Int, b: Int) -> Tuple[Int, Int]:
        return self.usv_span_with(a, b, 0)

    def from_usv_with(self, count: Int, key: UInt64) -> Int:
        var marks = checkpoints(self.s, key).marks.copy()
        var idx = _sat_dec(_pp_usv_le(marks, count))
        var m = marks[idx]
        var n = self.s.byte_length()
        var seen = m.usv
        var p = m.byte
        while p < n:
            if seen >= count:
                return p
            seen += 1
            p += char_len_at(self.s, p)
        return n

    def from_usv(self, count: Int) -> Int:
        return self.from_usv_with(count, 0)

    def checked_from_usv_with(self, target: Int, key: UInt64) -> Optional[Int]:
        """Converts USV index `target` to a UTF-8 byte offset; `None` past the USV count."""
        if target == 0:
            return Optional[Int](0)
        var cp = checkpoints(self.s, key)
        if cp.total:
            var total = cp.total.value()
            if target > total:
                return None
            if target == total:
                return Optional[Int](self.s.byte_length())
        var idx = _sat_dec(_pp_usv_le(cp.marks, target))
        var m = cp.marks[idx]
        var n = self.s.byte_length()
        var seen = m.usv
        var p = m.byte
        while p < n:
            if seen == target:
                return Optional[Int](p)
            seen += 1
            p += char_len_at(self.s, p)
        if seen == target:
            return Optional[Int](n)
        return None


struct LongText(Copyable, Movable):
    var text: Text
    var selection: TextSelection

    def __init__(out self, var text: Text, selection: TextSelection):
        self.text = text^
        self.selection = selection


def long_text(node: NodeRef) -> Optional[LongText]:
    """The text value and self-targeted selection when `node` uses Rune's long-text protocol."""
    if not is_text_input(node) or is_password_input(node) or supports_text_ranges(node):
        return None
    var data = node._node()
    var selection = node_text_selection(data)
    if not selection:
        return None
    var id = node.id()
    var sel = selection.value()
    if sel.anchor.node != id or sel.focus.node != id:
        return None
    var v = node_value(data)
    return Optional[LongText](LongText(Text(v.value() if v else String("")), sel))


def long_text_selection(node: NodeId, anchor: Int, focus: Int) -> TextSelection:
    """Helper for callers constructing self-targeted long-text selections."""
    return TextSelection(TextPosition(node, anchor), TextPosition(node, focus))
