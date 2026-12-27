# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Immutable external glyph geometry, indexed by UTF-8 content and logical lines."""
from std.math import inf, isfinite
from std.memory import ArcPointer, Pointer
from rune_alloc.alloc_sort import PairU64U32, f32_sort_key, sort_u64_u32_pairs
from rune_text_types.tt_direction import Direction, first_strong_char
from rune_unicode.utf8 import is_boundary, utf8_len

comptime PositionedRect = SIMD[DType.float32, 4]
comptime ViewSize = SIMD[DType.float32, 2]


@fieldwise_init
struct _PositionedLine(Copyable, ImplicitlyCopyable):
    var byte_start: UInt32
    var byte_end: UInt32
    var vis_byte_end: UInt32
    var char_start: UInt32
    var vis_char_end: UInt32
    var x0: Float32
    var y0: Float32
    var x1: Float32
    var y1: Float32
    var visual_count: UInt32
    var first_visual: UInt32
    var last_visual: UInt32
    var rtl: Bool

    @staticmethod
    def empty(start: Int, end: Int, visual_end: Int, char_start: Int, char_end: Int) -> _PositionedLine:
        return _PositionedLine(
            UInt32(start), UInt32(end), UInt32(visual_end), UInt32(char_start), UInt32(char_end),
            0.0, 0.0, 0.0, 0.0, 0, 0, 0, False,
        )


@fieldwise_init
struct _YLineEntry(Copyable, ImplicitlyCopyable):
    var line_idx: UInt32
    var y0: Float32
    var y1: Float32
    var max_y1: Float32


@fieldwise_init
struct _PositionedGeometry(Movable):
    var text: String
    var char_bytes: List[UInt32]
    var rects: List[PositionedRect]
    var lines: List[_PositionedLine]
    var y_order: List[_YLineEntry]
    var bounds: PositionedRect


def _sanitize_rect(rect: PositionedRect) -> PositionedRect:
    if (isfinite(rect[0]) and isfinite(rect[1]) and isfinite(rect[2]) and isfinite(rect[3])
        and rect[2] > 0.0 and rect[3] > 0.0 and isfinite(rect[0] + rect[2]) and isfinite(rect[1] + rect[3])):
        return rect
    return PositionedRect(0.0)


def _is_visual(rect: PositionedRect) -> Bool:
    return rect[2] > 0.0 and rect[3] > 0.0


def same_visual_row(a: PositionedRect, b: PositionedRect) -> Bool:
    var overlap = min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1])
    var min_height = min(a[3], b[3])
    return overlap > 0.0 and min_height > 0.0 and overlap >= 0.35 * min_height


def _geometry_direction(rects: Span[PositionedRect, _], start: Int, end: Int) -> Tuple[Optional[Bool], Bool]:
    var row_first = Optional[PositionedRect]()
    var row_last = PositionedRect(0.0)
    for i in range(start, end):
        var rect = rects[i]
        if not _is_visual(rect):
            continue
        if row_first:
            var first = row_first.value()
            if same_visual_row(first, rect):
                row_last = rect
                continue
            var first_mid = first[0] + first[2] * 0.5
            var last_mid = row_last[0] + row_last[2] * 0.5
            if abs(first_mid - last_mid) > 0.01:
                return (Optional[Bool](first_mid > last_mid), True)
        row_first = rect
        row_last = rect
    if row_first:
        var first = row_first.value()
        var first_mid = first[0] + first[2] * 0.5
        var last_mid = row_last[0] + row_last[2] * 0.5
        if abs(first_mid - last_mid) > 0.01:
            return (Optional[Bool](first_mid > last_mid), True)
    return (Optional[Bool](), Bool(row_first))


@no_inline
def _ligature_step_offset(slot: Int, step: Float64) -> Float64:
    # Keep Rust's multiplication rounding before adding the group's origin.
    return Float64(slot) * step


def _subdivide_ligatures(
    mut rects: List[PositionedRect], bytes: Span[UInt8, _],
    char_bytes: Span[UInt32, _], start: Int, end: Int, line_rtl: Bool,
):
    var i = start
    while i < end:
        var first = rects[i]
        if not _is_visual(first):
            i += 1
            continue
        var x0 = Float64(first[0])
        var y0 = Float64(first[1])
        var x1 = Float64(first[0] + first[2])
        var y1 = Float64(first[1] + first[3])
        var j = i + 1
        while j < end and _is_visual(rects[j]):
            var rect = rects[j]
            if not same_visual_row(first, rect):
                break
            var cx0 = Float64(rect[0])
            var cy0 = Float64(rect[1])
            var cx1 = Float64(rect[0] + rect[2])
            var cy1 = Float64(rect[1] + rect[3])
            var overlap = min(x1, cx1) - max(x0, cx0)
            var min_width = min(x1 - x0, Float64(rect[2]))
            var same_span = abs(cx0 - x0) <= 0.01 and abs(cx1 - x1) <= 0.01
            if not (same_span or overlap > 0.6 * min_width):
                break
            x0 = min(x0, cx0)
            y0 = min(y0, cy0)
            x1 = max(x1, cx1)
            y1 = max(y1, cy1)
            j += 1
        var count = j - i
        if count > 1:
            var text = String(unsafe_from_utf8=bytes[Int(char_bytes[i]):Int(char_bytes[j])])
            var direction = first_strong_char(text, False)
            var rtl = direction.value() == Direction.Rtl if direction else line_rtl
            var max_f32 = Float64(Float32.max_finite)
            var height = Float32(min(max(y1 - y0, 0.0), max_f32))
            var step = (x1 - x0) / Float64(count)
            for m in range(count):
                var slot = count - 1 - m if rtl else m
                var sx0 = Float32(min(max(x0 + _ligature_step_offset(slot, step), -max_f32), max_f32))
                var sx1 = x1 if slot + 1 == count else x0 + _ligature_step_offset(slot + 1, step)
                var width = Float32(min(max(sx1 - Float64(sx0), Float64(1.1754943508222875e-38)), max_f32))
                rects[i + m] = _sanitize_rect(PositionedRect(sx0, Float32(y0), width, height))
        i = j


def _split_lines(
    bytes: Span[UInt8, _], char_bytes: Span[UInt32, _], mut rects: List[PositionedRect],
) -> List[_PositionedLine]:
    var lines = List[_PositionedLine]()
    var line_start = 0
    var line_char_start = 0
    for ci in range(len(rects)):
        var byte = Int(char_bytes[ci])
        if bytes[byte] != 10:
            continue
        var has_cr = ci > line_char_start and byte > line_start and bytes[byte - 1] == 13
        var visual_byte_end = byte - Int(has_cr)
        var visual_char_end = ci - Int(has_cr)
        rects[ci] = PositionedRect(0.0)
        if has_cr:
            rects[ci - 1] = PositionedRect(0.0)
        lines.append(_PositionedLine.empty(line_start, byte + 1, visual_byte_end, line_char_start, visual_char_end))
        line_start = byte + 1
        line_char_start = ci + 1
    if line_start < len(bytes):
        lines.append(_PositionedLine.empty(line_start, len(bytes), len(bytes), line_char_start, len(rects)))
    return lines^


def _resolve_geometry(
    bytes: Span[UInt8, _], char_bytes: Span[UInt32, _], mut rects: List[PositionedRect],
    mut lines: List[_PositionedLine], mut y_order: List[_YLineEntry],
) -> PositionedRect:
    var positive_inf = inf[DType.float32]()
    var page_x0 = positive_inf
    var page_y0 = positive_inf
    var page_x1 = -positive_inf
    var page_y1 = -positive_inf
    var y_indices = List[PairU64U32](capacity=len(lines))
    var prev_rtl = False
    for li in range(len(lines)):
        var line = lines[li]
        var cs = Int(line.char_start)
        var ve = Int(line.vis_char_end)
        var geometry = _geometry_direction(Span(rects), cs, ve)
        if geometry[0]:
            line.rtl = geometry[0].value()
        else:
            var text = String(unsafe_from_utf8=bytes[Int(line.byte_start):Int(line.vis_byte_end)])
            var direction = first_strong_char(text, False)
            line.rtl = direction.value() == Direction.Rtl if direction else not geometry[1] and prev_rtl
        prev_rtl = line.rtl
        _subdivide_ligatures(rects, bytes, char_bytes, cs, ve, line.rtl)
        var lx0 = positive_inf
        var ly0 = positive_inf
        var lx1 = -positive_inf
        var ly1 = -positive_inf
        for ci in range(cs, ve):
            var rect = rects[ci]
            if not _is_visual(rect):
                continue
            if line.visual_count == 0:
                line.first_visual = UInt32(ci)
            line.last_visual = UInt32(ci)
            line.visual_count += 1
            lx0 = min(lx0, rect[0])
            ly0 = min(ly0, rect[1])
            lx1 = max(lx1, rect[0] + rect[2])
            ly1 = max(ly1, rect[1] + rect[3])
        if line.visual_count > 0:
            line.x0 = lx0
            line.y0 = ly0
            line.x1 = lx1
            line.y1 = ly1
            page_x0 = min(page_x0, lx0)
            page_y0 = min(page_y0, ly0)
            page_x1 = max(page_x1, lx1)
            page_y1 = max(page_y1, ly1)
            var sort_key = (UInt64(f32_sort_key(ly0)) << 32) | UInt64(f32_sort_key(lx0))
            y_indices.append(PairU64U32(sort_key, UInt32(li)))
        lines[li] = line

    sort_u64_u32_pairs(y_indices)
    var max_y = -positive_inf
    for entry in y_indices:
        var line = lines[Int(entry.value)]
        max_y = max(max_y, line.y1)
        y_order.append(_YLineEntry(entry.value, line.y0, line.y1, max_y))
    var bounds = PositionedRect(0.0)
    if isfinite(page_x0) and isfinite(page_y0) and isfinite(page_x1) and isfinite(page_y1):
        var max_f32 = Float64(Float32.max_finite)
        var width = Float32(min(max(Float64(page_x1) - Float64(page_x0), 0.0), max_f32))
        var height = Float32(min(max(Float64(page_y1) - Float64(page_y0), 0.0), max_f32))
        bounds = PositionedRect(page_x0, page_y0, width, height)
    return bounds


struct PositionedText(Copyable, Sized):
    var _inner: ArcPointer[_PositionedGeometry]
    var _view_box: Optional[ViewSize]

    def __init__(out self, var text: String, var rects: List[PositionedRect]):
        if text.byte_length() > Int(UInt32.max):
            var limit = Int(UInt32.max)
            while not is_boundary(text.as_bytes(), limit):
                limit -= 1
            var trimmed = String(unsafe_from_utf8=text.as_bytes()[:limit])
            text = trimmed^
        var bytes = text.as_bytes()
        var char_bytes = List[UInt32](capacity=len(bytes) + 1)
        var byte = 0
        while byte < len(bytes):
            char_bytes.append(UInt32(byte))
            byte += utf8_len(bytes[byte])
        var count = len(char_bytes)
        char_bytes.append(UInt32(len(bytes)))

        rects.resize(count, PositionedRect(0.0))
        for i in range(count):
            rects[i] = _sanitize_rect(rects[i])
        var lines = _split_lines(bytes, Span(char_bytes), rects)
        var y_order = List[_YLineEntry](capacity=len(lines))
        var bounds = _resolve_geometry(bytes, Span(char_bytes), rects, lines, y_order)
        self._inner = ArcPointer(_PositionedGeometry(text^, char_bytes^, rects^, lines^, y_order^, bounds))
        self._view_box = None

    @staticmethod
    def new(var text: String, var rects: List[PositionedRect]) -> PositionedText:
        return PositionedText(text^, rects^)

    def text(ref self) -> StringSpan[origin_of(self)]:
        var bytes = self._inner[].text.as_bytes()
        # The shared geometry retains the String for the life of this borrow.
        var data = Pointer[UInt8, origin_of(self)](unsafe_from_address=Int(bytes.unsafe_ptr()))
        return StringSpan(unsafe_from_utf8=Span(unsafe_ptr=data, length=len(bytes)))

    def __len__(self) -> Int:
        return self._inner[].text.byte_length()

    def is_empty(self) -> Bool:
        return len(self) == 0

    def char_count(self) -> Int:
        return len(self._inner[].rects)

    def bounds(self) -> PositionedRect:
        return self._inner[].bounds

    def line_count(self) -> Int:
        return len(self._inner[].lines)

    def view_box(var self, width: Float32, height: Float32) -> PositionedText:
        self._view_box = None
        if isfinite(width) and isfinite(height) and width > 0.0 and height > 0.0:
            self._view_box = ViewSize(width, height)
        return self^

    def view_box_size(self) -> Optional[ViewSize]:
        return self._view_box

    def scale_for(self, content_width: Float32, content_height: Float32) -> ViewSize:
        if not self._view_box:
            return ViewSize(1.0)
        var size = self._view_box.value()
        return ViewSize(
            content_width / size[0] if isfinite(content_width) and content_width > 0.0 else 0.0,
            content_height / size[1] if isfinite(content_height) and content_height > 0.0 else 0.0,
        )
