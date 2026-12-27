# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/blocks/refdef.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CommonMark section 4.7 link reference definition parser."""

from rune_markdown.md_types import LinkDef, ReferenceDefinitions, SpanLine
from rune_markdown.md_util import (
    MAX_LABEL_CHARS,
    is_ascii_punct,
    is_blank_slice,
    is_space_or_tab,
    normalize_label,
    push_cp,
    sub,
    unescape_and_decode,
    utf8_len_at,
)

comptime RD_PENDING = 0
comptime RD_WAIT = 1
comptime RD_DEAD = 2


@fieldwise_init
struct RefDefState(Copyable, ImplicitlyCopyable):
    """Monotonic per-paragraph retry state (kind: pending / waiting for a closing byte / dead)."""

    var kind: Int
    var byte: UInt8
    var scanned_lines: Int

    @staticmethod
    def pending() -> RefDefState:
        return RefDefState(RD_PENDING, 0, 0)

    @staticmethod
    def dead() -> RefDefState:
        return RefDefState(RD_DEAD, 0, 0)

    @staticmethod
    def wait(byte: UInt8, scanned_lines: Int) -> RefDefState:
        return RefDefState(RD_WAIT, byte, scanned_lines)


def _line_has_unescaped(bytes: List[UInt8], start: Int, end: Int, target: UInt8) -> Bool:
    var i = start
    while i < end:
        var b = bytes[i]
        if b == target:
            return True
        if b == 92 and i + 1 < end and is_ascii_punct(bytes[i + 1]):
            i += 2
            continue
        i += 1
    return False


def can_retry_refdefs(bytes: List[UInt8], lines: List[SpanLine], mut state: RefDefState) -> Bool:
    if state.kind == RD_PENDING:
        if len(lines) == 0:
            return False
        var first = lines[0]
        var pos = first.start
        while pos < first.end and is_space_or_tab(bytes[pos]):
            pos += 1
        if pos < first.end and bytes[pos] == 91:
            return True
        state = RefDefState.dead()
        return False
    if state.kind == RD_WAIT:
        var start = min(state.scanned_lines, len(lines))
        var byte = state.byte
        for k in range(start, len(lines)):
            if _line_has_unescaped(bytes, lines[k].start, lines[k].end, byte):
                state = RefDefState.pending()
                return True
        state = RefDefState.wait(byte, len(lines))
        return False
    return False


struct ParseOne(Copyable, Movable):
    var ok: Bool
    var consumed: Int
    var key: String
    var def_: LinkDef
    var err: RefDefState

    def __init__(out self):
        self.ok = False
        self.consumed = 0
        self.key = String()
        self.def_ = LinkDef()
        self.err = RefDefState.dead()


def _fail(state: RefDefState) -> ParseOne:
    var r = ParseOne()
    r.err = state
    return r^


def extract_refdefs(
    bytes: List[UInt8],
    mut lines: List[SpanLine],
    mut refdefs: ReferenceDefinitions,
    mut state: RefDefState,
    at_close: Bool,
):
    """Extracts leading link reference definitions from `lines`, removing consumed lines."""
    if len(lines) == 0:
        state = RefDefState.pending()
        return
    if at_close and state.kind == RD_WAIT:
        state = RefDefState.pending()
    if not can_retry_refdefs(bytes, lines, state):
        return
    var consumed_total = 0
    var next_state = RefDefState.pending()
    while consumed_total < len(lines):
        var r = parse_one(bytes, lines, consumed_total, at_close)
        if r.ok:
            _ = refdefs.insert_normalized(r.key.copy(), r.def_.copy())
            consumed_total += r.consumed
        else:
            next_state = r.err
            break
    if consumed_total > 0:
        var rest = List[SpanLine]()
        for k in range(consumed_total, len(lines)):
            rest.append(lines[k])
        lines = rest^
    if next_state.kind == RD_WAIT:
        next_state.scanned_lines = len(lines)
    state = next_state


def _skip_opt_ws_one_nl(bytes: List[UInt8], lines: List[SpanLine], base: Int, mut li: Int, mut pos: Int) -> Bool:
    var saw_ws = False
    while pos < lines[base + li].end and is_space_or_tab(bytes[pos]):
        pos += 1
        saw_ws = True
    if pos >= lines[base + li].end and base + li + 1 < len(lines):
        li += 1
        pos = lines[base + li].start
        while pos < lines[base + li].end and is_space_or_tab(bytes[pos]):
            pos += 1
        return True
    return saw_ws


struct Dest(Copyable, Movable):
    var ok: Bool
    var start: Int
    var end: Int
    var next: Int

    def __init__(out self):
        self.ok = False
        self.start = 0
        self.end = 0
        self.next = 0


def parse_destination(bytes: List[UInt8], start: Int, line_end: Int) -> Dest:
    var r = Dest()
    if bytes[start] == 60:
        var i = start + 1
        while i < line_end:
            var b = bytes[i]
            if b == 62:
                r.ok = True
                r.start = start + 1
                r.end = i
                r.next = i + 1
                return r^
            if b == 60 or b == 10 or b == 13:
                return r^
            if b == 92 and i + 1 < line_end and is_ascii_punct(bytes[i + 1]):
                i += 2
            else:
                i += 1
        return r^
    var i = start
    var parens = 0
    while i < line_end:
        var b = bytes[i]
        if b <= 0x20 or b == 0x7F:
            break
        if b == 92 and i + 1 < line_end and is_ascii_punct(bytes[i + 1]):
            i += 2
        elif b == 40:
            parens += 1
            if parens > 32:
                return r^
            i += 1
        elif b == 41:
            if parens == 0:
                return r^
            parens -= 1
            i += 1
        else:
            i += 1
    if i == start or parens != 0:
        return r^
    r.ok = True
    r.start = start
    r.end = i
    r.next = i
    return r^


struct TitleScan(Copyable, Movable):
    # 0 matched, 1 unclosed, 2 invalid
    var kind: Int
    var title: String
    var owned: Int
    var li: Int
    var close: UInt8

    def __init__(out self):
        self.kind = 2
        self.title = String()
        self.owned = 0
        self.li = 0
        self.close = 0


def _owned_len(bytes: List[UInt8], start: Int, end: Int, decoded: String) -> Int:
    """Length a `Cow::Owned` would carry: zero when unescaping left the slice unchanged."""
    if decoded.byte_length() == end - start and decoded == sub(bytes, start, end):
        return 0
    return decoded.byte_length()


def parse_title(bytes: List[UInt8], lines: List[SpanLine], base: Int, start_li: Int, start_pos: Int) -> TitleScan:
    var res = TitleScan()
    var open_b = bytes[start_pos]
    var close = open_b
    if open_b == 40:
        close = 41
    var first_inner = start_pos + 1
    var li = start_li
    var pos = first_inner
    while True:
        if pos >= lines[base + li].end:
            li += 1
            if base + li >= len(lines):
                res.kind = 1
                res.close = close
                return res^
            pos = lines[base + li].start
            continue
        var b = bytes[pos]
        if b == close:
            if is_blank_slice(bytes, pos + 1, lines[base + li].end):
                res.li = li
                res.owned = pos
                break
            return res^
        if open_b == 40 and b == 40:
            return res^
        if b == 92 and pos + 1 < lines[base + li].end and is_ascii_punct(bytes[pos + 1]):
            pos += 2
            continue
        pos += 1
    var end_li = res.li
    var close_pos = res.owned
    if end_li == start_li:
        var t = unescape_and_decode(bytes, first_inner, close_pos)
        res.owned = _owned_len(bytes, first_inner, close_pos, t)
        res.title = t^
        res.kind = 0
        res.li = end_li
        return res^
    var buf = List[UInt8]()
    for k in range(first_inner, lines[base + start_li].end):
        buf.append(bytes[k])
    for k in range(start_li + 1, end_li):
        buf.append(10)
        for q in range(lines[base + k].start, lines[base + k].end):
            buf.append(bytes[q])
    buf.append(10)
    for q in range(lines[base + end_li].start, close_pos):
        buf.append(bytes[q])
    var t = unescape_and_decode(buf, 0, len(buf))
    res.owned = t.byte_length()
    res.title = t^
    res.kind = 0
    res.li = end_li
    return res^


def parse_one(bytes: List[UInt8], lines: List[SpanLine], base: Int, at_close: Bool) -> ParseOne:
    """Parses one definition starting at `lines[base]`; `li` values are relative to `base`."""
    var nlines = len(lines) - base
    var li = 0
    var def_start = lines[base].start
    var pos = def_start
    while pos < lines[base].end and is_space_or_tab(bytes[pos]):
        pos += 1
    if pos >= lines[base].end or bytes[pos] != 91:
        return _fail(RefDefState.dead())
    pos += 1

    # 1. Link label.
    var label_raw = List[UInt8]()
    var chars = 0
    while True:
        if pos >= lines[base + li].end:
            li += 1
            if li >= nlines:
                if chars + 1 > MAX_LABEL_CHARS:
                    return _fail(RefDefState.dead())
                return _fail(RefDefState.wait(93, nlines))
            chars += 1
            if chars > MAX_LABEL_CHARS:
                return _fail(RefDefState.dead())
            label_raw.append(10)
            pos = lines[base + li].start
            continue
        var b = bytes[pos]
        if b == 93:
            break
        if b == 91:
            return _fail(RefDefState.dead())
        if b == 92 and pos + 1 < lines[base + li].end and is_ascii_punct(bytes[pos + 1]):
            chars += 2
            if chars > MAX_LABEL_CHARS:
                return _fail(RefDefState.dead())
            label_raw.append(92)
            label_raw.append(bytes[pos + 1])
            pos += 2
            continue
        chars += 1
        if chars > MAX_LABEL_CHARS:
            return _fail(RefDefState.dead())
        var n = utf8_len_at(bytes, pos)
        for k in range(n):
            label_raw.append(bytes[pos + k])
        pos += n
    if pos + 1 >= lines[base + li].end or bytes[pos + 1] != 58:
        return _fail(RefDefState.dead())
    pos += 2
    var keyo = normalize_label(label_raw, 0, len(label_raw))
    if not keyo:
        return _fail(RefDefState.dead())
    var key = keyo.take()

    # 2. Optional spaces/tabs and up to one line ending before the destination.
    var label_end_li = li
    _ = _skip_opt_ws_one_nl(bytes, lines, base, li, pos)
    if pos >= lines[base + li].end:
        if li == label_end_li:
            return _fail(RefDefState.pending())
        return _fail(RefDefState.dead())

    # 3. Link destination.
    var dst = parse_destination(bytes, pos, lines[base + li].end)
    if not dst.ok:
        return _fail(RefDefState.dead())
    pos = dst.next
    var dest_li = li
    var dest_ends_line = is_blank_slice(bytes, pos, lines[base + li].end)

    # 4. Optional title.
    var title_unclosed = False
    var title_close: UInt8 = 0
    var saw_ws = _skip_opt_ws_one_nl(bytes, lines, base, li, pos)
    if saw_ws and pos < lines[base + li].end and (bytes[pos] == 34 or bytes[pos] == 39 or bytes[pos] == 40):
        var ts = parse_title(bytes, lines, base, li, pos)
        if ts.kind == 0:
            var d = unescape_and_decode(bytes, dst.start, dst.end)
            var r = ParseOne()
            r.ok = True
            r.consumed = ts.li + 1
            r.key = key^
            r.def_.dest_owned = _owned_len(bytes, dst.start, dst.end, d)
            r.def_.dest = d^
            r.def_.title = ts.title.copy()
            r.def_.title_owned = ts.owned
            r.def_.has_title = True
            r.def_.span_start = def_start
            r.def_.span_end = lines[base + ts.li].end
            return r^
        elif ts.kind == 1:
            title_unclosed = True
            title_close = ts.close

    if not at_close:
        if title_unclosed:
            return _fail(RefDefState.wait(title_close, nlines))
    if dest_ends_line:
        var d = unescape_and_decode(bytes, dst.start, dst.end)
        var r = ParseOne()
        r.ok = True
        r.consumed = dest_li + 1
        r.key = key^
        r.def_.dest_owned = _owned_len(bytes, dst.start, dst.end, d)
        r.def_.dest = d^
        r.def_.has_title = False
        r.def_.span_start = def_start
        r.def_.span_end = lines[base + dest_li].end
        return r^
    if title_unclosed:
        return _fail(RefDefState.wait(title_close, nlines))
    return _fail(RefDefState.dead())
