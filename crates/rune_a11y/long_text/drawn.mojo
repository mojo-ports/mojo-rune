# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/long_text/drawn.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Drawn visual-line band extraction, spelling-span resolution, geometry, and hit testing for long
text fields (part 84.5).

Deviations from the Rust form:
- `marked_run_at` takes a `mode` in place of the two closures: `0` = spelling error, `1` = format
  run (`text_attributes_differ` against `default_node`).
- `drawn_state` uses a stable insertion sort on `(start, end)` in place of the two-pass LSD sort
  (same order for ties).
- `DrawnLine.node` is a `NodeRef`; node data is read through `NodeRef._node()` copies.
- `visual_lines` and `bands` return `List[Tuple[Int, Int]]` and `List[Band]`.
"""
from std.collections import Optional
from std.math import inf, isfinite

from rune_a11y.geometry import Point, Rect
from rune_a11y.long_text.mod import LINE_CLASS, LINES_BOX_CLASS, Text, Unit
from rune_a11y.model.props import (
    author_id as node_author_id,
    bounds as node_bounds,
    character_lengths as node_character_lengths,
    character_positions as node_character_positions,
    character_widths as node_character_widths,
    class_name as node_class_name,
    is_spelling_error as node_is_spelling_error,
    next_on_line as node_next_on_line,
    previous_on_line as node_previous_on_line,
    text_direction as node_text_direction,
    text_selection as node_text_selection,
)
from rune_a11y.roles import Role, TextDirection
from rune_a11y.text.node import text_attributes_differ
from rune_a11y.tree.node_ref import NodeRef


@fieldwise_init
struct DrawnLine(Copyable, ImplicitlyCopyable, Movable):
    """One visual line (or spelling segment) currently drawn for a long text field."""

    var start: Int
    var end: Int
    var node: NodeRef


struct DrawnState(Copyable, Movable):
    """Drawn-line metadata published on a long text field for the current tree snapshot."""

    var lines: List[DrawnLine]
    var content_key: UInt64
    var upstream_caret: Bool
    var caret_byte: Int

    def __init__(out self, var lines: List[DrawnLine], content_key: UInt64, upstream_caret: Bool, caret_byte: Int):
        self.lines = lines^
        self.content_key = content_key
        self.upstream_caret = upstream_caret
        self.caret_byte = caret_byte


@fieldwise_init
struct Band(Copyable, ImplicitlyCopyable, Movable):
    var start: Int
    var end: Int
    var first: Int
    var count: Int


def _find_lines_box(node: NodeRef) -> Optional[NodeRef]:
    for c in node.children():
        if c.role() == Role.GenericContainer:
            var cn = node_class_name(c._node())
            if cn and cn.value() == LINES_BOX_CLASS:
                return Optional[NodeRef](c)
    return None


def _digit(b: UInt8, radix: Int) -> Int:
    var c = Int(b)
    var v = -1
    if c >= 48 and c <= 57:
        v = c - 48
    elif c >= 97 and c <= 102:
        v = c - 87
    elif c >= 65 and c <= 70:
        v = c - 55
    if v >= radix:
        return -1
    return v


def _parse_uint(s: String, radix: Int) -> Optional[UInt64]:
    """Unsigned parse of a non-empty digit string; `None` on a bad digit or overflow."""
    var bytes = s.as_bytes()
    if len(bytes) == 0:
        return None
    var acc = UInt64(0)
    for b in bytes:
        var d = _digit(b, radix)
        if d < 0:
            return None
        var r = UInt64(radix)
        if acc > (UInt64.max - UInt64(d)) // r:
            return None
        acc = acc * r + UInt64(d)
    return Optional[UInt64](acc)


def _split_once(s: String) -> Optional[Tuple[String, String]]:
    """`split_once(':')`."""
    var bytes = s.as_bytes()
    for k in range(len(bytes)):
        if bytes[k] == 58:
            return Optional[Tuple[String, String]]((String(s[byte=0:k]), String(s[byte = k + 1 : len(bytes)])))
    return None


def content_key(node: NodeRef) -> UInt64:
    """Content fingerprint from the `\\x1frune-lines` child container, or `0` when absent."""
    var box_node = _find_lines_box(node)
    if not box_node:
        return 0
    var aid = node_author_id(box_node.value()._node())
    if not aid:
        return 0
    var parts = _split_once(aid.value())
    if not parts:
        return 0
    var k = _parse_uint(parts.value()[0], 16)
    if k:
        return k.value()
    return 0


def _before(a: DrawnLine, b: DrawnLine) -> Bool:
    """`(a.start, a.end) < (b.start, b.end)`."""
    return a.start < b.start or (a.start == b.start and a.end < b.end)


def drawn_state(node: NodeRef, text: Text) -> DrawnState:
    """Sorted, non-overlapping drawn visual lines attached under `\\x1frune-lines`."""
    var caret_byte = 0
    var sel = node_text_selection(node._node())
    if sel:
        caret_byte = text.clamp(sel.value().focus.character_index)
    var box_node = _find_lines_box(node)
    if not box_node:
        return DrawnState(List[DrawnLine](), 0, False, caret_byte)
    var key = UInt64(0)
    var upstream_caret = False
    var box_aid = node_author_id(box_node.value()._node())
    if box_aid:
        var parts = _split_once(box_aid.value())
        if parts:
            var k = _parse_uint(parts.value()[0], 16)
            key = k.value() if k else UInt64(0)
            upstream_caret = parts.value()[1] == "1"

    var raw = List[DrawnLine]()
    var is_sorted = True
    for child in box_node.value().children():
        if child.role() != Role.GenericContainer:
            continue
        var cn = node_class_name(child._node())
        if not (cn and cn.value() == LINE_CLASS):
            continue
        var aid = node_author_id(child._node())
        if not aid:
            continue
        var ab = _split_once(aid.value())
        if not ab:
            continue
        var pa = _parse_uint(ab.value()[0], 10)
        var pb = _parse_uint(ab.value()[1], 10)
        if not pa or not pb:
            continue
        var a = Int(min(pa.value(), UInt64(Int.max)))
        var b = Int(min(pb.value(), UInt64(Int.max)))
        var start = text.clamp(a)
        var end = text.clamp(b)
        if end < start:
            end = start
        var d = DrawnLine(start, end, child)
        if is_sorted and len(raw) > 0 and _before(d, raw[len(raw) - 1]):
            is_sorted = False
        raw.append(d)
    if not is_sorted:
        for i in range(1, len(raw)):
            var cur = raw[i]
            var j = i
            while j > 0 and _before(cur, raw[j - 1]):
                raw[j] = raw[j - 1]
                j -= 1
            raw[j] = cur
    var kept = List[DrawnLine]()
    var have_prev = False
    var ps = 0
    var pe = 0
    for d in raw:
        if have_prev and (d.start < pe or (d.start == ps and d.end == pe)):
            continue
        ps = d.start
        pe = d.end
        have_prev = True
        kept.append(d)
    return DrawnState(kept^, key, upstream_caret, caret_byte)


def drawn_lines(node: NodeRef, text: Text) -> List[DrawnLine]:
    return drawn_state(node, text).lines.copy()


def continues_prev(drawn: List[DrawnLine], k: Int) -> Bool:
    return k > 0 and Bool(node_previous_on_line(drawn[k].node._node())) and drawn[k - 1].end == drawn[k].start


def continues_next(drawn: List[DrawnLine], k: Int) -> Bool:
    return k + 1 < len(drawn) and Bool(node_next_on_line(drawn[k].node._node())) and drawn[k + 1].start == drawn[k].end


def visual_lines(drawn: List[DrawnLine]) -> List[Tuple[Int, Int]]:
    var out = List[Tuple[Int, Int]]()
    for k in range(len(drawn)):
        if continues_prev(drawn, k) and len(out) > 0:
            var last = out[len(out) - 1]
            out[len(out) - 1] = (last[0], drawn[k].end)
        else:
            out.append((drawn[k].start, drawn[k].end))
    return out^


def spelling_spans(drawn: List[DrawnLine]) -> List[Tuple[Int, Int]]:
    """Merged contiguous UTF-8 byte spans of drawn segments marked `is_spelling_error()`."""
    var out = List[Tuple[Int, Int]]()
    for d in drawn:
        if d.start < d.end and node_is_spelling_error(d.node._node()):
            if len(out) > 0 and out[len(out) - 1][1] == d.start:
                var last = out[len(out) - 1]
                out[len(out) - 1] = (last[0], d.end)
            else:
                out.append((d.start, d.end))
    return out^


def _is_marked(d: DrawnLine, mode: Int, default_node: NodeRef) -> Bool:
    if mode == 0:
        return node_is_spelling_error(d.node._node())
    return text_attributes_differ(d.node, default_node)


def _matches_hit(anchor: DrawnLine, other: DrawnLine, mode: Int) -> Bool:
    if mode == 0:
        return node_is_spelling_error(other.node._node())
    return not text_attributes_differ(anchor.node, other.node)


def marked_run_start(drawn: List[DrawnLine], hit: Int, mode: Int) -> Int:
    """Leftmost byte of the contiguous marked run anchored at `drawn[hit]`."""
    var anchor = drawn[hit]
    var start = anchor.start
    var i = hit
    while i > 0:
        i -= 1
        var prev = drawn[i]
        if prev.start >= prev.end:
            continue
        if prev.end != start or not _matches_hit(anchor, prev, mode):
            break
        start = prev.start
    return start


def marked_run_at(
    drawn: List[DrawnLine], text_len: Int, at_in: Int, mode: Int, default_node: NodeRef
) -> Tuple[Int, Int, Bool]:
    """Contiguous `(start, end, is_marked)` byte span containing `at` over sorted, non-overlapping
    `drawn` lines. Empty lines are skipped; unmarked lines and gaps merge into default runs."""
    var at = at_in if at_in < text_len else text_len
    if at == text_len:
        var i = len(drawn)
        while i > 0:
            i -= 1
            var d = drawn[i]
            if d.start >= d.end or not _is_marked(d, mode, default_node):
                continue
            if d.end == text_len:
                return (marked_run_start(drawn, i, mode), text_len, True)
            return (d.end, text_len, False)
        return (0, text_len, False)
    var idx = 0
    while idx < len(drawn) and drawn[idx].end <= at:
        idx += 1
    var right_start = idx
    if idx < len(drawn) and drawn[idx].start <= at:
        var anchor = drawn[idx]
        if _is_marked(anchor, mode, default_node):
            var start = marked_run_start(drawn, idx, mode)
            var end = anchor.end
            for j in range(idx + 1, len(drawn)):
                var nx = drawn[j]
                if nx.start >= nx.end:
                    continue
                if nx.start != end or not _matches_hit(anchor, nx, mode):
                    break
                end = nx.end
            return (start, end, True)
        right_start = idx + 1
    var start = 0
    var q = idx
    while q > 0:
        q -= 1
        if drawn[q].start < drawn[q].end and _is_marked(drawn[q], mode, default_node):
            start = drawn[q].end
            break
    var end = text_len
    for j in range(right_start, len(drawn)):
        if drawn[j].start < drawn[j].end and _is_marked(drawn[j], mode, default_node):
            end = drawn[j].start
            break
    return (start, end, False)


def spelling_run_at(drawn: List[DrawnLine], text_len: Int, at: Int) -> Tuple[Int, Int, Bool]:
    """Contiguous `(start, end, is_spelling_error)` byte span containing `at`."""
    # `default_node` is unused in spelling mode; any drawn node stands in.
    if len(drawn) == 0:
        return (0, text_len, False)
    return marked_run_at(drawn, text_len, at, 0, drawn[0].node)


def format_run_at(drawn: List[DrawnLine], text_len: Int, at: Int, default_node: NodeRef) -> Tuple[Int, Int]:
    """Contiguous `(start, end)` span containing `at` with uniform formatting attributes; bytes
    outside `drawn` inherit `default_node`."""
    var r = marked_run_at(drawn, text_len, at, 1, default_node)
    return (r[0], r[1])


def page_start_at(text: Text, state: DrawnState, at: Int, page_in: Int) -> Int:
    var page = page_in if page_in > 1 else 1
    var idx = text.line_of_in(text.clamp(at), state)
    var ln = text.line_in(idx - (idx % page), state)
    if ln:
        return ln.value()[0]
    return 0


def page_next_at(text: Text, state: DrawnState, at_in: Int, page_in: Int) -> Int:
    var at = text.clamp(at_in)
    if at >= text.len():
        return text.len()
    var page = page_in if page_in > 1 else 1
    var idx = text.line_of_in(at, state)
    var next_idx = idx - (idx % page) + page
    var tl = text.line_in(next_idx, state)
    var target = tl.value()[0] if tl else text.len()
    if target > at:
        return min(target, text.len())
    # Upstream caret pinned to a soft-wrapped line end can map `at` to the previous page's last
    # line while `next_idx` starts at `at`; advance one full page before falling back to one char.
    var al = text.line_in(next_idx + page, state)
    var after = al.value()[0] if al else text.len()
    if after > at:
        return min(after, text.len())
    return text.next(at, Unit.Character)


def page_prev_at(text: Text, state: DrawnState, at_in: Int, page_in: Int) -> Int:
    var at = text.clamp(at_in)
    if at == 0:
        return 0
    var page = page_in if page_in > 1 else 1
    var idx = text.line_of_in(at, state)
    var lsl = text.line_in(idx, state)
    var ls = lsl.value()[0] if lsl else 0
    var rem = idx % page
    var target_idx: Int
    if at == ls and rem == 0:
        target_idx = idx - page if idx > page else 0
    else:
        target_idx = idx - rem
    var tl = text.line_in(target_idx, state)
    var target = tl.value()[0] if tl else 0
    if target < at:
        return target
    var prev = 0
    if idx > 0:
        var pl = text.line_in(idx - 1, state)
        prev = pl.value()[0] if pl else 0
    if prev < at:
        return prev
    return text.prev(at, Unit.Character)


def move_page_range(
    text: Text, mut state: DrawnState, mut start: Int, mut end: Int, page: Int, count: Int
) -> Int:
    """Moves `start..end` by `count` pages of `page` lines, clearing `state.upstream_caret` when
    normalizing a non-degenerate range."""
    var degenerate = start == end
    var cur: Int
    if degenerate:
        cur = text.clamp(start)
    else:
        state.upstream_caret = False
        cur = page_start_at(text, state, start, page)
    var forward = count > 0
    var moved = 0
    for _ in range(count if count > 0 else -count):
        var nxt = page_next_at(text, state, cur, page) if forward else page_prev_at(text, state, cur, page)
        if nxt == cur:
            break
        cur = nxt
        moved += 1
    if moved != 0:
        start = cur
        end = cur if (degenerate or cur >= text.len()) else page_next_at(text, state, cur, page)
    return moved if forward else -moved


def spelling_in_range(drawn: List[DrawnLine], text_len: Int, a_in: Int, b_in: Int) -> Optional[Bool]:
    """Spelling state across `a..b`: `True` all misspelled, `False` all clean, `None` mixed."""
    var a = min(min(a_in, b_in), text_len)
    var b = min(max(a_in, b_in), text_len)
    if a == b:
        return Optional[Bool](spelling_run_at(drawn, text_len, a)[2])
    var idx = 0
    while idx < len(drawn) and drawn[idx].end <= a:
        idx += 1
    var cursor = a
    for j in range(idx, len(drawn)):
        var d = drawn[j]
        if d.start >= b:
            break
        if d.start >= d.end or not node_is_spelling_error(d.node._node()):
            continue
        if d.start > cursor:
            return None
        cursor = min(b, d.end)
        if cursor >= b:
            return Optional[Bool](True)
    if cursor > a:
        return None
    return Optional[Bool](False)


def is_visual_line_end(drawn: List[DrawnLine], at: Int) -> Bool:
    """Whether byte `at` sits at the end of a non-empty drawn visual line."""
    for k in range(len(drawn)):
        var d = drawn[k]
        if d.end == at and d.start < at and not continues_next(drawn, k):
            return True
    return False


def bands(vlines: List[Tuple[Int, Int]]) -> List[Band]:
    var out = List[Band]()
    for idx in range(len(vlines)):
        var start = vlines[idx][0]
        var end = vlines[idx][1]
        if len(out) > 0 and out[len(out) - 1].end == start:
            var last = out[len(out) - 1]
            out[len(out) - 1] = Band(last.start, end, last.first, last.count + 1)
            continue
        out.append(Band(start, end, idx, 1))
    return out^


def line_is_rtl(line: NodeRef) -> Bool:
    var d = node_text_direction(line._node())
    return Bool(d) and d.value() == TextDirection.RightToLeft


def line_is_hard_end(text: Text, end: Int) -> Bool:
    return end > 0 and end - 1 < text.len() and text.s.as_bytes()[end - 1] == 10


def rect_is_finite(rect: Rect) -> Bool:
    return rect.is_finite()


def transform_finite_rect(node: NodeRef, rect: Rect) -> Optional[Rect]:
    if not rect_is_finite(rect):
        return None
    var t = node.transform().transform_rect_bbox(rect)
    if rect_is_finite(t):
        return Optional[Rect](t)
    return None


def _bounds_finite(node: NodeRef) -> Optional[Rect]:
    var b = node_bounds(node._node())
    if b and rect_is_finite(b.value()):
        return b
    return None


def _line_width(node: NodeRef) -> Float64:
    var b = node_bounds(node._node())
    if b:
        var w = b.value().width()
        if isfinite(w):
            return w
    return 0.0


def caret_x_in_line(line: NodeRef, rel_byte: Int, trailing_edge: Bool) -> Float64:
    var n = line._node()
    var rtl = line_is_rtl(line)
    var w = _line_width(line)
    if trailing_edge:
        return 0.0 if rtl else w
    var lengths = node_character_lengths(n)
    var pos_o = node_character_positions(n)
    var wid_o = node_character_widths(n)
    var positions = pos_o.value().copy() if pos_o else List[Float32]()
    var widths = wid_o.value().copy() if wid_o else List[Float32]()
    var nl = len(lengths)
    if nl == 0 or len(positions) < nl or len(widths) < nl:
        return 0.0 if ((rel_byte == 0) != rtl) else w
    var seen = 0
    for k in range(nl):
        var ln = Int(lengths[k])
        var nxt = seen + ln
        var matched = rel_byte < nxt or (rel_byte == seen and ln == 0)
        seen = nxt
        if not matched:
            continue
        var pos = positions[k]
        var width = widths[k]
        if not isfinite(pos) or not isfinite(width):
            continue
        var x0 = Float64(pos)
        var x1 = x0 + Float64(width)
        var cluster_rtl: Bool
        if (
            k + 1 < nl
            and width > 0.0
            and isfinite(widths[k + 1])
            and widths[k + 1] > 0.0
            and isfinite(positions[k + 1])
        ):
            cluster_rtl = positions[k + 1] < pos
        elif (
            k > 0
            and width > 0.0
            and isfinite(widths[k - 1])
            and widths[k - 1] > 0.0
            and isfinite(positions[k - 1])
        ):
            cluster_rtl = pos < positions[k - 1]
        else:
            cluster_rtl = rtl
        return x1 if cluster_rtl else x0
    return 0.0 if ((rel_byte == 0) != rtl) else w


def span_x_in_line(line: NodeRef, rel_start: Int, rel_end: Int) -> Tuple[Float64, Float64]:
    var n = line._node()
    var w = _line_width(line)
    var lengths = node_character_lengths(n)
    var pos_o = node_character_positions(n)
    var wid_o = node_character_widths(n)
    var positions = pos_o.value().copy() if pos_o else List[Float32]()
    var widths = wid_o.value().copy() if wid_o else List[Float32]()
    var nl = len(lengths)
    if nl == 0 or len(positions) < nl or len(widths) < nl:
        return (0.0, w)
    var seen = 0
    var min_x = inf[DType.float64]()
    var max_x = -inf[DType.float64]()
    for k in range(nl):
        var nxt = seen + Int(lengths[k])
        if nxt > rel_start and seen < rel_end:
            var pos = positions[k]
            var width = widths[k]
            if isfinite(pos) and isfinite(width):
                var x0 = Float64(pos)
                var wd = Float64(width)
                var x1 = x0 + (wd if wd > 0.0 else 0.0)
                min_x = min(min_x, x0)
                max_x = max(max_x, x1)
        seen = nxt
    if isfinite(min_x) and isfinite(max_x):
        return (min_x, max(max_x, min_x))
    var x = caret_x_in_line(line, rel_start, False)
    return (x, x)


def _caret_rect(d: DrawnLine, x: Float64) -> List[Rect]:
    var out = List[Rect]()
    var r = _bounds_finite(d.node)
    if not r:
        return out^
    var rect = r.value()
    var left = rect.x0 + x
    rect.x0 = left
    rect.x1 = left
    var t = transform_finite_rect(d.node, rect)
    if t:
        out.append(t.value())
    return out^


def bounding_boxes(node: NodeRef, text: Text, a_in: Int, b_in: Int) -> List[Rect]:
    """Transformed bounding boxes (root/window coordinates) for the drawn portion of `a..b`."""
    var a = text.clamp(min(a_in, b_in))
    var b = text.clamp(max(a_in, b_in))
    var state = drawn_state(node, text)
    ref drawn = state.lines
    var out = List[Rect]()
    if len(drawn) == 0:
        return out^
    if a == b:
        var idx = 0
        while idx < len(drawn) and drawn[idx].end < a:
            idx += 1
        if state.upstream_caret and a == state.caret_byte and idx < len(drawn):
            var d = drawn[idx]
            if (
                a == d.end
                and d.start < d.end
                and not continues_next(drawn, idx)
                and not line_is_hard_end(text, d.end)
                and Bool(_bounds_finite(d.node))
            ):
                return _caret_rect(d, caret_x_in_line(d.node, a - d.start, True))
        var k = idx
        while k < len(drawn) and drawn[k].start <= a:
            var d = drawn[k]
            var hit = (
                (d.start <= a and a < d.end)
                or (d.start == a and d.end == a)
                or (
                    a == d.end
                    and not line_is_hard_end(text, d.end)
                    and (k + 1 >= len(drawn) or drawn[k + 1].start != a)
                )
            )
            if hit:
                if not _bounds_finite(d.node):
                    return out^
                var rel = a - d.start
                return _caret_rect(d, caret_x_in_line(d.node, rel if rel > 0 else 0, False))
            k += 1
        return out^
    var start_idx = 0
    while start_idx < len(drawn) and drawn[start_idx].end <= a:
        start_idx += 1
    for j in range(start_idx, len(drawn)):
        var d = drawn[j]
        if d.start >= b:
            break
        var ov_start = max(a, d.start)
        var ov_end = min(b, d.end)
        if ov_start >= ov_end:
            continue
        var r = _bounds_finite(d.node)
        if not r:
            continue
        var rect = r.value()
        if ov_start > d.start or ov_end < d.end:
            var orig_left = rect.x0
            var xs = span_x_in_line(d.node, ov_start - d.start, ov_end - d.start)
            rect.x0 = orig_left + xs[0]
            rect.x1 = orig_left + xs[1]
        var t = transform_finite_rect(d.node, rect)
        if t:
            out.append(t.value())
    return out^


def _dist(ln: DrawnLine, point: Point) -> Tuple[Float64, Float64]:
    var r = _bounds_finite(ln.node)
    if not r:
        var big = inf[DType.float64]()
        return (big, big)
    var rc = r.value()
    var dy = 0.0
    if point.y < rc.y0:
        dy = rc.y0 - point.y
    elif point.y > rc.y1:
        dy = point.y - rc.y1
    var dx = 0.0
    if point.x < rc.x0:
        dx = rc.x0 - point.x
    elif point.x > rc.x1:
        dx = point.x - rc.x1
    return (dy, dx)


def byte_at_point(node: NodeRef, text: Text, point: Point, for_char: Bool) -> Optional[Int]:
    """Byte offset in `text` at `point` (in `node`'s local coordinate space)."""
    if not isfinite(point.x) or not isfinite(point.y):
        return None
    var drawn = drawn_lines(node, text)
    if len(drawn) == 0:
        return None
    var best = 0
    var bd = _dist(drawn[0], point)
    for i in range(1, len(drawn)):
        var cd = _dist(drawn[i], point)
        if cd[0] < bd[0] or (cd[0] == bd[0] and cd[1] < bd[1]):
            best = i
            bd = cd
    var d = drawn[best]
    var bounds_o = _bounds_finite(d.node)
    if not bounds_o:
        return None
    var bounds = bounds_o.value()
    var rel_x = Float32(point.x - bounds.x0)
    var n = d.node._node()
    var rtl = line_is_rtl(d.node)
    var lengths = node_character_lengths(n)
    var pos_o = node_character_positions(n)
    var wid_o = node_character_widths(n)
    var positions = pos_o.value().copy() if pos_o else List[Float32]()
    var widths = wid_o.value().copy() if wid_o else List[Float32]()
    var nl = len(lengths)
    if nl == 0 or len(positions) < nl or len(widths) < nl:
        return Optional[Int](d.start)
    var byte_off = 0
    var min_x = inf[DType.float32]()
    var max_x = -inf[DType.float32]()
    for k in range(nl):
        var w = widths[k]
        var x0 = positions[k]
        if isfinite(w) and isfinite(x0) and w > 0.0:
            var x1 = x0 + w
            if isfinite(x1):
                min_x = min(min_x, x0)
                max_x = max(max_x, x1)
                if rel_x >= x0 and rel_x < x1:
                    return Optional[Int](text.clamp(d.start + byte_off))
        byte_off += Int(lengths[k])
    var bytes = text.s.as_bytes()
    var trim = 0
    if d.end >= d.start + 2 and d.end <= len(bytes) and bytes[d.end - 2] == 13 and bytes[d.end - 1] == 10:
        trim = 2
    elif d.end > d.start and d.end <= len(bytes) and bytes[d.end - 1] == 10:
        trim = 1
    var le = text.clamp(d.end - trim if d.end > trim else 0)
    var line_end = le if le > d.start else d.start
    var leading = (rel_x >= max_x) if rtl else (rel_x <= min_x)
    if leading:
        return Optional[Int](d.start)
    if for_char and trim == 0 and line_end > d.start:
        var p = text.prev(line_end, Unit.Character)
        return Optional[Int](p if p > d.start else d.start)
    return Optional[Int](line_end)
