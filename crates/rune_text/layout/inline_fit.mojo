# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/inline_fit.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Predict and resolve line-height fitting for monospace padding spaces."""

from std.collections import List
from std.math import floor, round
from rune_core.tok import TextStyle
from rune_core.sort import sort_usize
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.unicode import Whitespace, is_zero_width_format_control
from rune_text.engine.views.mod import lines
from rune_text.layout.shape_styles.mod import ShapedPill
from rune_text_types.tt_span import LineHeightMode, Span as TextSpan, SpanStyle
from rune_text_types.tt_span_map import SpanMap, SpanMapEntry

comptime INLINE_ROOMS: Int = 8


struct FitRooms(Movable):
    """Small disjoint inline padding ranges or a normalized interval map."""

    var kind: Int
    var items: Array[Tuple[UInt32, UInt32, Float32], INLINE_ROOMS]
    var inline_len: Int
    var map: SpanMap[Float32]
    var map_items: List[SpanMapEntry[Float32]]

    def __init__(out self):
        self.kind = 0
        self.items = [
            (UInt32(0), UInt32(0), Float32(0.0)),
            (UInt32(0), UInt32(0), Float32(0.0)),
            (UInt32(0), UInt32(0), Float32(0.0)),
            (UInt32(0), UInt32(0), Float32(0.0)),
            (UInt32(0), UInt32(0), Float32(0.0)),
            (UInt32(0), UInt32(0), Float32(0.0)),
            (UInt32(0), UInt32(0), Float32(0.0)),
            (UInt32(0), UInt32(0), Float32(0.0)),
        ]
        self.inline_len = 0
        self.map = SpanMap[Float32]()
        self.map_items = List[SpanMapEntry[Float32]]()

    @staticmethod
    def empty() -> FitRooms:
        return FitRooms()

    @staticmethod
    def inline(values: List[Tuple[UInt32, UInt32, Float32]]) -> FitRooms:
        var out = FitRooms()
        out.inline_len = min(len(values), INLINE_ROOMS)
        for i in range(out.inline_len):
            out.items[i] = values[i]
        return out^

    @staticmethod
    def mapped(values: List[SpanMapEntry[Float32]]) -> FitRooms:
        var out = FitRooms()
        out.kind = 1
        out.map = SpanMap[Float32].new(values.copy())
        out.map_items = _flatten_rooms(values)
        return out^

    def is_empty(self) -> Bool:
        return self.inline_len == 0 if self.kind == 0 else self.map.is_empty()

    def contains(mut self, at: Int) -> Bool:
        if self.kind == 0:
            for i in range(self.inline_len):
                var item = self.items[i]
                if Int(item[0]) <= at and at < Int(item[1]):
                    return True
            return False
        return Bool(self.map.get(UInt(max(at, 0))))

    def overlaps(mut self, start: Int, end: Int) -> Bool:
        if start >= end:
            return False
        if self.kind == 0:
            for i in range(self.inline_len):
                var item = self.items[i]
                if Int(item[0]) < end and start < Int(item[1]):
                    return True
            return False
        return self.map.overlaps(UInt(max(start, 0)), UInt(max(end, 0)))

    def visit_in(
        self, start: Int, end: Int, mut out: List[Tuple[Int, Int, Float32]]
    ):
        if start >= end:
            return
        if self.kind == 0:
            for i in range(self.inline_len):
                var item = self.items[i]
                var a = max(start, Int(item[0]))
                var b = min(end, Int(item[1]))
                if a < b:
                    out.append((a, b, item[2]))
            return
        for i in range(len(self.map_items)):
            var entry = self.map_items[i].copy()
            var a = max(start, Int(entry.start))
            var b = min(end, Int(entry.end))
            if a < b:
                out.append((a, b, entry.value))


def _flatten_rooms(
    values: List[SpanMapEntry[Float32]],
) -> List[SpanMapEntry[Float32]]:
    var cuts = List[Int]()
    for entry in values:
        if entry.start < entry.end:
            cuts.append(Int(entry.start))
            cuts.append(Int(entry.end))
    sort_usize(cuts)
    var unique = List[Int]()
    for cut in cuts:
        if len(unique) == 0 or unique[len(unique) - 1] != cut:
            unique.append(cut)
    var out = List[SpanMapEntry[Float32]]()
    for i in range(max(len(unique) - 1, 0)):
        var start = unique[i]
        var end = unique[i + 1]
        var winner = -1
        for j in range(len(values)):
            if Int(values[j].start) <= start and end <= Int(values[j].end):
                winner = j
        if winner < 0:
            continue
        var value = values[winner].value
        if (
            len(out) > 0
            and out[len(out) - 1].end == UInt(start)
            and out[len(out) - 1].value.to_bits() == value.to_bits()
        ):
            out[len(out) - 1].end = UInt(end)
        else:
            out.append(SpanMapEntry[Float32](UInt(start), UInt(end), value))
    return out^


def is_pad_char(c: UInt32) -> Bool:
    return Whitespace.from_char(
        c
    ).is_whitespace() or is_zero_width_format_control(c)


def _all_pad_from(text: String, byte_start: Int) -> Bool:
    var suffix = String(text[byte=byte_start:])
    for cp in suffix.codepoints():
        if not is_pad_char(UInt32(cp.to_u32())):
            return False
    return True


def is_pad_str(text: String) -> Bool:
    """True for non-empty whitespace and zero-width format-control strings."""
    var bytes = text.as_bytes()
    if len(bytes) == 0:
        return False
    var i = 0
    while i < len(bytes):
        var b = bytes[i]
        if b == 32:
            i += 1
        elif b == 0xE2 and i + 2 < len(bytes):
            var b1 = bytes[i + 1]
            var b2 = bytes[i + 2]
            if (b1 == 0x80 and (b2 == 0x8B or b2 == 0xAF)) or (
                b1 == 0x81 and (b2 == 0xA6 or b2 == 0xA9)
            ):
                i += 3
            else:
                return _all_pad_from(text, i)
        elif b < 0x80:
            if b >= 9 and b <= 13:
                i += 1
            else:
                return False
        else:
            return _all_pad_from(text, i)
    return True


def _quantized(
    ascent: Float32, descent: Float32, line: Float32
) -> Tuple[Float32, Float32]:
    var a = Float32(round(ascent))
    var d = Float32(round(descent))
    var over = a + floor((line - a - d) / 2.0)
    return (over, line - over)


def _fit(
    a: Float32, d: Float32, own: Float32, over: Float32, under: Float32
) -> Optional[Float32]:
    var strut = _quantized(a, d, own)
    if strut[0] <= over and strut[1] <= under:
        return None
    var k = floor((own - a - d) / 2.0)
    for _ in range(64):
        var low = a + d + 2.0 * k
        var height = min(own, min(under + a + k, low + 2.0 - (1.0 / 64.0)))
        if a + k <= over and height >= low + 1.0e-3 and height > 0.0:
            return Optional[Float32](height)
        k -= 1.0
    return Optional[Float32](0.0)


def _fit_for_size(
    mut last_fit: Optional[Tuple[UInt32, Optional[Float32]]],
    size: Float32,
    line: Float32,
    style_size_px: Float32,
    strut: Tuple[Float32, Float32],
    over: Float32,
    under: Float32,
) -> Optional[Float32]:
    var bits = UInt32(size.to_bits())
    if last_fit and last_fit.value()[0] == bits:
        return last_fit.value()[1]
    var own = line / style_size_px * size
    var fit = _fit(
        Float32(round(strut[0] * size)),
        Float32(round(strut[1] * size)),
        own,
        over,
        under,
    )
    last_fit = Optional[Tuple[UInt32, Optional[Float32]]]((bits, fit))
    return fit


def _span_is_pad(text: String, start: Int, end: Int) -> Bool:
    if start < 0 or start >= end or end > text.byte_length():
        return False
    if not _is_boundary(text, start) or not _is_boundary(text, end):
        return False
    var sample = String(text[byte=start:end])
    return is_pad_str(sample)


def _contains_stands(pills: Span[ShapedPill, _], start: Int, end: Int) -> Bool:
    for pill in pills:
        if pill.stands and pill.range[0] < end and start < pill.range[1]:
            return True
    return False


def predict_mono_fits(
    text: String,
    spans: Span[TextSpan, _],
    flat_styles: Span[SpanStyle, _],
    pills: Span[ShapedPill, _],
    style: TextStyle,
    scale: Float32,
    strut: Tuple[Float32, Float32],
    has_mono_span: Bool,
) -> Tuple[List[Tuple[Int, Int, Float32]], FitRooms, Bool]:
    """Predict line-height overrides and reusable ranges for monospace padding.
    """
    if not has_mono_span or style.size <= 0.0 or scale <= 0.0:
        return (List[Tuple[Int, Int, Float32]](), FitRooms.empty(), True)
    var inline = List[Tuple[UInt32, UInt32, Float32]]()
    var spill = List[SpanMapEntry[Float32]]()
    var disjoint = True
    var last_end = 0
    var has_other_sized = False
    var text_len = text.byte_length()
    for span in spans:
        if not span.size:
            continue
        var size_pt = span.size.value()
        if span.start >= span.end:
            continue
        var start = Int(span.start)
        var end = Int(span.end)
        if (
            not span.mono
            and size_pt < style.size
            and _span_is_pad(text, start, end)
        ):
            if start < last_end:
                disjoint = False
            last_end = max(last_end, end)
            if len(spill) == 0 and len(inline) < INLINE_ROOMS:
                inline.append((span.start, span.end, size_pt))
            else:
                if len(spill) == 0:
                    for item in inline:
                        spill.append(
                            SpanMapEntry[Float32](
                                UInt(item[0]), UInt(item[1]), item[2]
                            )
                        )
                spill.append(
                    SpanMapEntry[Float32](UInt(start), UInt(end), size_pt)
                )
        else:
            has_other_sized = True
    if len(inline) == 0 and len(spill) == 0:
        return (List[Tuple[Int, Int, Float32]](), FitRooms.empty(), True)

    var rooms: FitRooms
    if len(spill) == 0 and disjoint:
        rooms = FitRooms.inline(inline)
    elif len(spill) == 0:
        var raw = List[SpanMapEntry[Float32]]()
        for item in inline:
            raw.append(
                SpanMapEntry[Float32](UInt(item[0]), UInt(item[1]), item[2])
            )
        rooms = FitRooms.mapped(raw)
    else:
        rooms = FitRooms.mapped(spill)

    var ascent = strut[0] * style.size * scale
    var descent = strut[1] * style.size * scale
    var style_size_px = style.size * scale
    var line = style.line_px() * scale
    var edges = _quantized(ascent, descent, line)
    var out = List[Tuple[Int, Int, Float32]]()
    var last_fit = Optional[Tuple[UInt32, Optional[Float32]]]()
    var had_any_fit = False
    var visits = List[Tuple[Int, Int, Float32]]()
    rooms.visit_in(0, text_len, visits)
    for room in visits:
        if _contains_stands(pills, room[0], room[1]):
            continue
        var size = room[2] * scale
        if size > style_size_px + 1.0e-3:
            continue
        var fit_px = _fit_for_size(
            last_fit, size, line, style_size_px, strut, edges[0], edges[1]
        )
        if not fit_px:
            continue
        had_any_fit = True
        var lh = fit_px.value() / scale
        if (
            len(out) > 0
            and out[len(out) - 1][1] == room[0]
            and out[len(out) - 1][2] == lh
        ):
            var previous = out[len(out) - 1]
            out[len(out) - 1] = (previous[0], room[1], previous[2])
        else:
            out.append((room[0], room[1], lh))

    if len(out) > 0 and len(flat_styles) > 0:
        var kept = List[Tuple[Int, Int, Float32]]()
        for fit in out:
            var masked = False
            for flat in flat_styles:
                var mode = flat.span_line_height_mode()
                if mode and mode.value() != LineHeightMode.Relative:
                    var start = Int(flat.start())
                    var end = Int(flat.end())
                    if start < fit[1] and fit[0] < end:
                        masked = True
                        break
            if not masked:
                kept.append(fit)
        out = kept^
    var exact_empty = not had_any_fit
    for pill in pills:
        if pill.stands:
            exact_empty = False
    if exact_empty and has_other_sized:
        for span in spans:
            if not span.size or span.start >= span.end:
                continue
            var size_pt = span.size.value()
            var start = Int(span.start)
            var end = Int(span.end)
            if (
                not span.mono
                and size_pt < style.size
                and _span_is_pad(text, start, end)
            ):
                continue
            var start_clamped = min(start, text_len)
            var end_clamped = min(end, text_len)
            if start_clamped < end_clamped and (
                not _is_boundary(text, start_clamped)
                or not _is_boundary(text, end_clamped)
                or rooms.overlaps(start_clamped, end_clamped)
            ):
                exact_empty = False
                break
    return (out^, rooms^, exact_empty)


def mono_fits(
    mut layout: BrokenParagraph,
    mut rooms: FitRooms,
    style: TextStyle,
    scale: Float32,
    strut: Tuple[Float32, Float32],
) -> List[Tuple[Int, Int, Float32]]:
    """Resolve fitted line heights from actual shaped monospace-padding runs."""
    if rooms.is_empty() or style.size <= 0.0 or scale <= 0.0:
        return List[Tuple[Int, Int, Float32]]()
    var ascent = strut[0] * style.size * scale
    var descent = strut[1] * style.size * scale
    var style_size_px = style.size * scale
    var line = style.line_px() * scale
    var edges = _quantized(ascent, descent, line)
    var out = List[Tuple[Int, Int, Float32]]()
    var last_fit = Optional[Tuple[UInt32, Optional[Float32]]]()
    var line_views = lines(layout)
    for _ in range(line_views.len()):
        var line_view = line_views.next().value()
        var runs = line_view.runs()
        while True:
            var maybe_run = runs.next()
            if not maybe_run:
                break
            var run = maybe_run.value()
            var bounds = run.text_range()
            if bounds[0] >= bounds[1] or not rooms.contains(bounds[0]):
                continue
            var size = run.font_size()
            if size > style_size_px + 1.0e-3:
                continue
            var fit_px = _fit_for_size(
                last_fit, size, line, style_size_px, strut, edges[0], edges[1]
            )
            if not fit_px:
                continue
            var lh = fit_px.value() / scale
            if (
                len(out) > 0
                and out[len(out) - 1][1] == bounds[0]
                and out[len(out) - 1][2] == lh
            ):
                var previous = out[len(out) - 1]
                out[len(out) - 1] = (previous[0], bounds[1], previous[2])
            else:
                out.append((bounds[0], bounds[1], lh))
    return out^


def _is_boundary(text: String, at: Int) -> Bool:
    var bytes = text.as_bytes()
    if at <= 0 or at >= len(bytes):
        return True
    return (bytes[at] & 0xC0) != 0x80
