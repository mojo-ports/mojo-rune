# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/columns.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Partition one shaped paragraph into visual columns.

ColumnLayout borrows its BrokenParagraph through a non-owning pointer. TextSystem construction
and ownership glue is kept with TextSystem in step 50.1.
"""
from std.collections import List, Optional
from std.math import isfinite
from std.memory import Pointer

from rune_core.text import Affinity
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.views.mod import LineView, get as get_line
from rune_text_types.engine_types import BreakReason
from rune_text_types.tt_spec import ColumnPolicy, TextColumns


comptime SEQUENTIAL_SLACK_PX: Float64 = 1.0 / 32.0
comptime MAX_CONSTRAINED_DP_CELLS = 262_144
comptime DP_NONE: UInt32 = 0xFFFFFFFF
comptime F32_MAX: Float32 = 3.402823466e38


@fieldwise_init
struct ColumnSlice(Copyable, Equatable, ImplicitlyCopyable):
    """A contiguous range of visual lines placed in one column."""

    var lines: Tuple[Int, Int]
    var x: Float32
    var y_offset: Float32
    var col_width: Float32
    var height: Float32
    var byte_range: Tuple[Int, Int]

    def contains_line(self, line_ix: Int) -> Bool:
        return self.lines[0] <= line_ix and line_ix < self.lines[1]


@fieldwise_init
struct ColumnLayout(Movable):
    """A shaped paragraph partitioned into side-by-side visual columns."""

    var layout: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var columns: List[ColumnSlice]
    var config: TextColumns
    var col_width: Float32
    var gap_px: Float32
    var width: Float32
    var full_width: Float32
    var height: Float32
    var rtl: Bool

    @staticmethod
    def column_width_for(
        max_width: Optional[Float32], config: TextColumns, scale: Float32
    ) -> Optional[Float32]:
        var w = _sanitize_width(max_width)
        if not w:
            return None
        if not config.is_active():
            return w
        var n = Float32(config.count())
        var gap_px = _clamp_nonneg(config.gap() * _sanitize_scale(scale))
        var gutters = _clamp_nonneg(gap_px * (n - 1.0))
        return Optional[Float32](max((w.value() - gutters) / n, Float32(0.0)))

    @staticmethod
    def build(
        layout: Pointer[BrokenParagraph, MutUntrackedOrigin],
        config: TextColumns,
        scale: Float32,
        max_width: Optional[Float32],
        max_height: Optional[Float32],
    ) -> ColumnLayout:
        return ColumnLayout.build_clamped(
            layout, config, scale, max_width, max_height, 0
        )

    @staticmethod
    def build_clamped(
        layout: Pointer[BrokenParagraph, MutUntrackedOrigin],
        config: TextColumns,
        scale: Float32,
        max_width: Optional[Float32],
        max_height: Optional[Float32],
        max_lines: Int,
    ) -> ColumnLayout:
        var count = max(config.count(), 1)
        var n_f = Float32(count)
        var scale_value = _sanitize_scale(scale)
        var max_width_value = _sanitize_width(max_width)
        var gap_px = (
            _clamp_nonneg(config.gap() * scale_value)
            if count > 1
            else Float32(0.0)
        )
        var gutters = _clamp_nonneg(gap_px * (n_f - 1.0))
        var has_content = _layout_has_content(layout)
        var lfw = _clamp_nonneg(layout[].full_width) if has_content else Float32(0.0)
        var lw = _clamp_nonneg(layout[].width) if has_content else Float32(0.0)
        var col_w = (
            max((max_width_value.value() - gutters) / n_f, Float32(0.0))
            if max_width_value
            else lfw
        )
        var line_count = len(layout[].lines)
        if max_lines > 0:
            line_count = min(line_count, max_lines)

        var bounds = List[Tuple[Float32, Float32]]()
        bounds.reserve(line_count)
        for li in range(line_count):
            var line = get_line(layout[], li)
            if line:
                var m = line.value().metrics()
                bounds.append((m.block_min_coord, max(m.block_max_coord, m.block_min_coord)))

        var orphans = Int(config.orphan_lines())
        var widows = Int(config.widow_lines())
        var ranges = List[Tuple[Int, Int]]()
        if len(bounds) > 0:
            if (
                count <= 1
                or len(bounds) <= 1
                or (
                    config.column_policy() == ColumnPolicy.Sequential
                    and (not max_height or not isfinite(max_height.value()))
                )
            ):
                ranges.append((0, len(bounds)))
            elif orphans <= 1 and widows <= 1:
                if config.column_policy() == ColumnPolicy.Balanced:
                    ranges = _partition_balanced(bounds, count)
                else:
                    ranges = _partition_sequential(bounds, count, max_height)
            else:
                var paragraphs = _paragraph_bounds(layout, line_count)
                if config.column_policy() == ColumnPolicy.Balanced:
                    ranges = _partition_balanced_constrained(
                        bounds, paragraphs, count, orphans, widows
                    )
                else:
                    ranges = _partition_sequential_constrained(
                        bounds, paragraphs, count, max_height, orphans, widows
                    )

        var columns = List[ColumnSlice]()
        columns.reserve(len(ranges))
        var max_col_h = Float32(0.0)
        var rtl = layout[].shaped.base_level.is_rtl()
        var stride = _clamp_nonneg(col_w + gap_px)
        for ci in range(len(ranges)):
            var line_start = ranges[ci][0]
            var line_end = ranges[ci][1]
            var top = bounds[line_start][0]
            var bot = bounds[line_end - 1][1]
            var h = max(bot - top, Float32(0.0))
            max_col_h = max(max_col_h, h)
            var x_index = count - 1 - ci if rtl else ci
            var x = _clamp_nonneg(Float32(x_index) * stride)
            var byte_start = Int(9223372036854775807)
            var byte_end = 0
            for li in range(line_start, line_end):
                var line = get_line(layout[], li)
                if line:
                    var byte_range = line.value().text_range()
                    if byte_range[0] <= byte_range[1]:
                        byte_start = min(byte_start, byte_range[0])
                        byte_end = max(byte_end, byte_range[1])
            var byte_range = (byte_start, byte_end) if byte_start <= byte_end else (0, 0)
            columns.append(
                ColumnSlice((line_start, line_end), x, -top, col_w, h, byte_range)
            )

        var width = Float32(0.0)
        if len(columns) > 0 and not (len(columns) == 1 and lw == 0.0):
            width = _clamp_nonneg(n_f * lw + gutters)
        var full_width = Float32(0.0)
        if len(columns) > 0 and not (len(columns) == 1 and lfw == 0.0):
            var track_w = (max(col_w, lfw) if max_width_value else lfw)
            full_width = _clamp_nonneg(n_f * track_w + gutters)
        return ColumnLayout(
            layout, columns^, config, col_w, gap_px, width, full_width, max_col_h, rtl
        )

    def column_count(self) -> Int:
        return len(self.columns)

    def is_rtl(self) -> Bool:
        return self.rtl

    def column_for_line(self, line_ix: Int) -> Optional[ColumnSlice]:
        var lo = 0
        var hi = len(self.columns)
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            if self.columns[mid].lines[1] <= line_ix:
                lo = mid + 1
            else:
                hi = mid
        if lo < len(self.columns) and self.columns[lo].contains_line(line_ix):
            return Optional[ColumnSlice](self.columns[lo])
        return None

    def column_index_for_byte(self, at: Int, affinity: Affinity) -> Optional[Int]:
        if len(self.columns) == 0:
            return None
        var line_ix = _line_index_for_cursor(self.layout, at, affinity)
        if not line_ix:
            return None
        var lo = 0
        var hi = len(self.columns)
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            if self.columns[mid].lines[1] <= line_ix.value():
                lo = mid + 1
            else:
                hi = mid
        return Optional[Int](min(lo, len(self.columns) - 1))

    def column_for_byte(self, at: Int, affinity: Affinity) -> Optional[ColumnSlice]:
        var index = self.column_index_for_byte(at, affinity)
        if not index:
            return None
        return Optional[ColumnSlice](self.columns[index.value()])

    def column_for_x(self, x: Float32) -> Optional[ColumnSlice]:
        if len(self.columns) == 0:
            return None
        if not isfinite(x):
            if x != x:
                return Optional[ColumnSlice](self.columns[0])
            var best = 0
            for i in range(1, len(self.columns)):
                if (x < 0.0 and self.columns[i].x < self.columns[best].x) or (
                    x > 0.0 and self.columns[i].x > self.columns[best].x
                ):
                    best = i
            return Optional[ColumnSlice](self.columns[best])
        for i in range(len(self.columns)):
            var col = self.columns[i]
            if x >= col.x and x <= col.x + col.col_width:
                return Optional[ColumnSlice](col)
        var best = 0
        var best_dist = _column_x_distance(self.columns[0], x)
        for i in range(1, len(self.columns)):
            var dist = _column_x_distance(self.columns[i], x)
            if dist < best_dist or (
                dist == best_dist and self.columns[i].x < self.columns[best].x
            ):
                best = i
                best_dist = dist
        return Optional[ColumnSlice](self.columns[best])


def _column_x_distance(column: ColumnSlice, x: Float32) -> Float32:
    if x < column.x:
        return column.x - x
    if x > column.x + column.col_width:
        return x - (column.x + column.col_width)
    return 0.0


def _line_matches_cursor(
    line_ix: Int, line_count: Int, line: LineView, at: Int, affinity: Affinity
) -> Bool:
    var byte_range = line.text_range()
    if at < byte_range[1]:
        return True
    if at == byte_range[1]:
        return line_ix + 1 == line_count or (
            line.break_reason() != BreakReason.Explicit
            and affinity == Affinity.Upstream
        )
    return False


def _line_index_for_cursor(
    layout: Pointer[BrokenParagraph, MutUntrackedOrigin], at: Int, affinity: Affinity
) -> Optional[Int]:
    var n = len(layout[].lines)
    if n == 0:
        return None
    var lo = 0
    var hi = n
    var found = -1
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var line = get_line(layout[], mid)
        if not line:
            return None
        var byte_range = line.value().text_range()
        if byte_range[0] <= byte_range[1]:
            if _line_matches_cursor(mid, n, line.value(), at, affinity):
                found = mid
                hi = mid
            else:
                lo = mid + 1
        else:
            var probe = mid + 1
            var right_index = -1
            var right_matches = False
            while probe < hi:
                var right = get_line(layout[], probe)
                if not right:
                    return None
                var right_range = right.value().text_range()
                if right_range[0] <= right_range[1]:
                    right_index = probe
                    right_matches = _line_matches_cursor(
                        probe, n, right.value(), at, affinity
                    )
                    break
                probe += 1
            if right_index >= 0 and right_matches:
                found = right_index
                hi = mid
            elif right_index >= 0:
                lo = right_index + 1
            else:
                hi = mid
    if found >= 0:
        var line = get_line(layout[], found)
        if not line:
            return None
        var byte_range = line.value().text_range()
        if (
            at < byte_range[1]
            and at == byte_range[0]
            and found > 0
            and affinity == Affinity.Upstream
        ):
            var previous = get_line(layout[], found - 1)
            if previous and previous.value().break_reason() != BreakReason.Explicit:
                return Optional[Int](found - 1)
        return Optional[Int](found)
    return Optional[Int](n - 1)


def _sanitize_scale(scale: Float32) -> Float32:
    if isfinite(scale) and scale > 0.0:
        return scale
    return 1.0


def _sanitize_width(width: Optional[Float32]) -> Optional[Float32]:
    if not width:
        return None
    var value = width.value()
    if value != value or value <= 0.0:
        return Optional[Float32](0.0)
    if isfinite(value):
        return Optional[Float32](value)
    return None


def _clamp_nonneg(value: Float32) -> Float32:
    if value != value or value <= 0.0:
        return 0.0
    return min(value, F32_MAX)


def _layout_has_content(layout: Pointer[BrokenParagraph, MutUntrackedOrigin]) -> Bool:
    return len(layout[].lines) > 0 and (
        layout[].shaped.text_len > 0 or len(layout[].shaped.inline_boxes) > 0
    )


def _span_height(bounds: List[Tuple[Float32, Float32]], start: Int, end: Int) -> Float64:
    return max(Float64(bounds[end - 1][1]) - Float64(bounds[start][0]), Float64(0.0))


def _partition_sequential(
    bounds: List[Tuple[Float32, Float32]], count: Int, max_height: Optional[Float32]
) -> List[Tuple[Int, Int]]:
    var out = List[Tuple[Int, Int]]()
    var length = len(bounds)
    if not max_height or not isfinite(max_height.value()):
        out.append((0, length))
        return out^
    var limit = Float64(max(max_height.value(), Float32(0.0))) + SEQUENTIAL_SLACK_PX
    var start = 0
    for col in range(count):
        if start >= length:
            break
        if col + 1 == count:
            out.append((start, length))
            break
        var end = start + 1
        while end < length and _span_height(bounds, start, end + 1) <= limit:
            end += 1
        out.append((start, end))
        start = end
    return out^


def _partition_balanced(
    bounds: List[Tuple[Float32, Float32]], count: Int
) -> List[Tuple[Int, Int]]:
    var length = len(bounds)
    var lo = Float64(0.0)
    for i in range(length):
        lo = max(lo, _span_height(bounds, i, i + 1))
    var hi = _span_height(bounds, 0, length)
    for _ in range(48):
        var mid = lo + (hi - lo) * 0.5
        if _balanced_fits(bounds, count, mid):
            hi = mid
        else:
            lo = mid
    var best = hi + 1e-5 * max(hi, Float64(1.0))
    var out = List[Tuple[Int, Int]]()
    var start = 0
    for col in range(count):
        if start >= length:
            break
        if col + 1 == count:
            out.append((start, length))
            break
        var end = start + 1
        while end < length and _span_height(bounds, start, end + 1) <= best:
            end += 1
        out.append((start, end))
        start = end
    return out^


def _balanced_fits(
    bounds: List[Tuple[Float32, Float32]], count: Int, cap: Float64
) -> Bool:
    var length = len(bounds)
    var columns = 0
    var start = 0
    while start < length:
        columns += 1
        if columns > count:
            return False
        var end = start + 1
        while end < length and _span_height(bounds, start, end + 1) <= cap:
            end += 1
        start = end
    return True


def _paragraph_bounds(
    layout: Pointer[BrokenParagraph, MutUntrackedOrigin], line_count: Int
) -> List[Tuple[Int, Int]]:
    var out = List[Tuple[Int, Int]]()
    var p_start = 0
    var count = 0
    for li in range(line_count):
        var line = get_line(layout[], li)
        if not line:
            continue
        count += 1
        if line.value().break_reason() == BreakReason.Explicit:
            for _ in range(p_start, count):
                out.append((p_start, count))
            p_start = count
    if p_start < count:
        for _ in range(p_start, count):
            out.append((p_start, count))
    return out^


struct _DpScratch(Movable):
    var valid_start: List[Bool]
    var end_ok: List[Bool]
    var max_end: List[UInt32]
    var prev_reach: List[Bool]
    var cur_reach: List[Bool]
    var prev_good: List[UInt32]
    var prev_good_ok: List[UInt32]
    var next: List[UInt32]

    def __init__(out self):
        self.valid_start = List[Bool]()
        self.end_ok = List[Bool]()
        self.max_end = List[UInt32]()
        self.prev_reach = List[Bool]()
        self.cur_reach = List[Bool]()
        self.prev_good = List[UInt32]()
        self.prev_good_ok = List[UInt32]()
        self.next = List[UInt32]()


def _dp_solve(
    bounds: List[Tuple[Float32, Float32]],
    paragraphs: List[Tuple[Int, Int]],
    count: Int,
    orphans: Int,
    widows: Int,
    cap: Float64,
    allow_last_overflow: Bool,
    reconstruct: Bool,
    mut scratch: _DpScratch,
    mut out: List[Tuple[Int, Int]],
) -> Bool:
    out.clear()
    var length = len(bounds)
    var cols = min(count, length)
    var cells = cols * length
    if cols <= 0 or cells <= 0 or cells > MAX_CONSTRAINED_DP_CELLS:
        return False

    scratch.valid_start.clear()
    scratch.end_ok.clear()
    scratch.max_end.clear()
    scratch.prev_reach.clear()
    scratch.cur_reach.clear()
    scratch.prev_good.clear()
    scratch.prev_good_ok.clear()
    scratch.next.clear()
    for _ in range(length + 1):
        scratch.valid_start.append(False)
        scratch.end_ok.append(False)
        scratch.prev_reach.append(False)
        scratch.cur_reach.append(False)
        scratch.prev_good.append(DP_NONE)
        scratch.prev_good_ok.append(DP_NONE)
    scratch.valid_start[length] = True

    for i in range(length):
        var paragraph = paragraphs[i]
        scratch.valid_start[i] = i == paragraph[0] or paragraph[1] - i >= widows
        var e = i + 1
        scratch.end_ok[e] = e == paragraph[1] or e - paragraph[0] >= orphans

    var r = 1
    for s in range(length):
        if r <= s:
            r = s + 1
        while r > s + 1 and _span_height(bounds, s, r) > cap:
            r -= 1
        while r < length and _span_height(bounds, s, r + 1) <= cap:
            r += 1
        scratch.max_end.append(UInt32(r))

    scratch.prev_reach[length] = True
    if reconstruct:
        for _ in range(cells):
            scratch.next.append(UInt32(0))

    for rem in range(1, cols + 1):
        var last_good = DP_NONE
        var last_good_ok = DP_NONE
        for e in range(length + 1):
            if scratch.prev_reach[e] and scratch.valid_start[e]:
                last_good = UInt32(e)
                if scratch.end_ok[e]:
                    last_good_ok = UInt32(e)
            scratch.prev_good[e] = last_good
            scratch.prev_good_ok[e] = last_good_ok

        for e in range(length + 1):
            scratch.cur_reach[e] = False
        scratch.cur_reach[length] = True
        var overflow_col = allow_last_overflow and rem == 1
        var row_off = (rem - 1) * length
        for s in range(length):
            if not scratch.valid_start[s]:
                continue
            var p_start = paragraphs[s][0]
            var p_end = paragraphs[s][1]
            var hi = length if overflow_col else Int(scratch.max_end[s])
            var chosen = UInt32(0)
            if hi >= p_end:
                var e2 = scratch.prev_good_ok[hi]
                if e2 != DP_NONE and Int(e2) >= p_end:
                    chosen = e2
            if chosen == 0 and p_end > 1:
                var min_step = orphans
                if s != p_start:
                    min_step = max(orphans, widows)
                var lo1 = s + min_step
                var hi1 = min(hi, p_end - 1)
                if lo1 <= hi1:
                    var e1 = scratch.prev_good[hi1]
                    if e1 != DP_NONE and Int(e1) >= lo1:
                        chosen = e1
            if chosen > 0:
                scratch.cur_reach[s] = True
                if reconstruct:
                    scratch.next[row_off + s] = chosen
        for e in range(length + 1):
            scratch.prev_reach[e] = scratch.cur_reach[e]

    if not scratch.prev_reach[0]:
        return False
    if not reconstruct:
        return True
    var s = 0
    for rem in range(cols, 0, -1):
        if s >= length:
            break
        var e = Int(scratch.next[(rem - 1) * length + s])
        if e <= s or e > length:
            return False
        out.append((s, e))
        s = e
    return True


def _partition_sequential_constrained(
    bounds: List[Tuple[Float32, Float32]],
    paragraphs: List[Tuple[Int, Int]],
    count: Int,
    max_height: Optional[Float32],
    orphans: Int,
    widows: Int,
) -> List[Tuple[Int, Int]]:
    var length = len(bounds)
    if not max_height or not isfinite(max_height.value()):
        var single = List[Tuple[Int, Int]]()
        single.append((0, length))
        return single^
    var limit = Float64(max(max_height.value(), Float32(0.0))) + SEQUENTIAL_SLACK_PX
    var scratch = _DpScratch()
    var out = List[Tuple[Int, Int]]()
    if _dp_solve(bounds, paragraphs, count, orphans, widows, limit, False, True, scratch, out):
        return out^
    if _dp_solve(bounds, paragraphs, count, orphans, widows, limit, True, True, scratch, out):
        return out^
    if widows > 1 and orphans > 1:
        if _dp_solve(bounds, paragraphs, count, orphans, 1, limit, False, True, scratch, out):
            return out^
        if _dp_solve(bounds, paragraphs, count, orphans, 1, limit, True, True, scratch, out):
            return out^
    return _partition_sequential(bounds, count, max_height)


def _partition_balanced_constrained(
    bounds: List[Tuple[Float32, Float32]],
    paragraphs: List[Tuple[Int, Int]],
    count: Int,
    orphans: Int,
    widows: Int,
) -> List[Tuple[Int, Int]]:
    var length = len(bounds)
    var scratch = _DpScratch()
    var probe = List[Tuple[Int, Int]]()
    var lo = Float64(0.0)
    for i in range(length):
        lo = max(lo, _span_height(bounds, i, i + 1))
    var hi = _span_height(bounds, 0, length)
    for _ in range(48):
        var mid = lo + (hi - lo) * 0.5
        if _dp_solve(bounds, paragraphs, count, orphans, widows, mid, False, False, scratch, probe):
            hi = mid
        else:
            lo = mid
    var best = hi + 1e-5 * max(hi, Float64(1.0))
    if _dp_solve(bounds, paragraphs, count, orphans, widows, best, False, True, scratch, probe):
        return probe^
    return _partition_balanced(bounds, count)


def partition_balanced_for_golden(
    bounds: List[Tuple[Float32, Float32]], count: Int,
    paragraphs: List[Tuple[Int, Int]], orphans: Int, widows: Int,
) -> List[Tuple[Int, Int]]:
    if orphans <= 1 and widows <= 1:
        return _partition_balanced(bounds, count)
    return _partition_balanced_constrained(bounds, paragraphs, count, orphans, widows)


def partition_sequential_for_golden(
    bounds: List[Tuple[Float32, Float32]], count: Int,
    max_height: Optional[Float32], paragraphs: List[Tuple[Int, Int]],
    orphans: Int, widows: Int,
) -> List[Tuple[Int, Int]]:
    if orphans <= 1 and widows <= 1:
        return _partition_sequential(bounds, count, max_height)
    return _partition_sequential_constrained(
        bounds, paragraphs, count, max_height, orphans, widows
    )
