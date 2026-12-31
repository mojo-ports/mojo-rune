# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/cursor.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Caret construction, hit testing, geometry, and vertical movement for laid out text."""

from std.collections import List, Optional
from std.math import isfinite

from rune_core.text import Affinity
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.views.mod import (
    InlineBoxView,
    LineMetrics,
    LineView,
    PositionedItem,
    cluster_at_byte,
    get,
)
from rune_text.shared_types_47_1 import line_for_cursor
from rune_text_types.engine_types import BoundingBox, BreakReason
from rune_text_types.tt_span import PILL_BARE, PILL_BOX


@fieldwise_init
struct Cursor(Copyable, Equatable, ImplicitlyCopyable):
    var byte_index: Int
    var side: Affinity

    @staticmethod
    def new(byte_index: Int, side: Affinity) -> Cursor:
        return Cursor(byte_index, side)

    @staticmethod
    def from_byte_index(
        mut layout: BrokenParagraph, byte_index: Int, side: Affinity
    ) -> Cursor:
        var text_len = Int(layout.shaped.text_len)
        if text_len <= 0:
            return Cursor(0, Affinity.Downstream)
        if byte_index >= text_len:
            return Cursor(text_len, side)
        var snapped = byte_index
        var cluster = cluster_at_byte(layout, byte_index)
        if cluster:
            var byte_range = cluster.value().text_range()
            if byte_index > byte_range[0] and byte_index < byte_range[1]:
                snapped = byte_range[0]
        return Cursor(snapped, side)

    @staticmethod
    def from_point(
        mut layout: BrokenParagraph, x: Float32, y: Float32
    ) -> Cursor:
        return cursor_from_point(layout, x, y)

    def index(self) -> Int:
        return self.byte_index

    def affinity(self) -> Affinity:
        return self.side

    def geometry(
        mut self, mut layout: BrokenParagraph, size: Float32
    ) -> BoundingBox:
        return cursor_geometry(self, layout, size)


def line_is_rtl(layout: BrokenParagraph, line_start: Int, valid: Bool) -> Bool:
    if not valid:
        return layout.shaped.base_level.is_rtl()
    var byte = UInt32(min(max(line_start, 0), Int(UInt32.max)))
    return layout.shaped.paragraph_level_at_byte(byte).is_rtl()


def line_has_mixed_dir(mut line: LineView, base_rtl: Bool) -> Bool:
    var runs = line.runs()
    while True:
        var next = runs.next()
        if not next:
            break
        if next.value().is_rtl() != base_rtl:
            return True
    return False


def line_vertical_bounds(line: LineMetrics) -> Tuple[Float32, Float32]:
    return (
        min(line.block_min_coord, line.content_block_min_coord),
        max(line.block_max_coord, line.content_block_max_coord),
    )


def snap_to_line_cluster(mut line: LineView, at: Int) -> Int:
    var clusters = line.visual_clusters()
    while True:
        var next = clusters.next()
        if not next:
            break
        var item = next.value()
        if item.cluster.is_hard_line_break():
            continue
        var r = item.cluster.text_range()
        if r[0] < at and at < r[1]:
            return r[0]
    return at


def trailing_affinity(
    layout: BrokenParagraph, line: LineView, line_index: Int, byte: Int
) -> Affinity:
    var r = line.text_range()
    if (
        r[0] <= r[1]
        and byte == r[1]
        and line.break_reason() != BreakReason.Explicit
        and line_index + 1 < len(layout.lines)
    ):
        return Affinity.Upstream
    return Affinity.Downstream


def primary_x_on_line(mut line: LineView, base_rtl: Bool, at: Int) -> Float32:
    var metrics = line.metrics()
    var snapped = snap_to_line_cluster(line, at)
    var have_first = False
    var first_x0 = Float32(0.0)
    var last_x1 = Float32(0.0)
    var have_prev = False
    var prev_idx = 0
    var prev_end = 0
    var prev_x = Float32(0.0)
    var prev_rtl = False
    var have_next = False
    var next_idx = 0
    var next_start = 0
    var next_x = Float32(0.0)
    var next_rtl = False
    var clusters = line.visual_clusters()
    var idx = 0
    while True:
        var next = clusters.next()
        if not next:
            break
        var item = next.value()
        if item.cluster.is_hard_line_break():
            continue
        if not have_first:
            have_first = True
            first_x0 = item.x0
        last_x1 = item.x1
        var r = item.cluster.text_range()
        var rtl = item.cluster.is_rtl()
        if r[1] <= snapped and (not have_prev or r[1] >= prev_end):
            have_prev = True
            prev_idx = idx
            prev_end = r[1]
            prev_x = item.x0 if rtl else item.x1
            prev_rtl = rtl
        if r[0] >= snapped and (not have_next or r[0] < next_start):
            have_next = True
            next_idx = idx
            next_start = r[0]
            next_x = item.x1 if rtl else item.x0
            next_rtl = rtl
        idx += 1
    if not have_first:
        return metrics.inline_min_coord + metrics.offset
    if have_prev and have_next:
        if prev_rtl == next_rtl:
            return prev_x
        var enclosing_rtl = prev_idx > next_idx
        return prev_x if prev_rtl == enclosing_rtl else next_x
    if have_prev:
        if prev_rtl == base_rtl:
            return prev_x
        return first_x0 if base_rtl else last_x1
    if have_next:
        if next_rtl == base_rtl:
            return next_x
        return last_x1 if base_rtl else first_x0
    return metrics.inline_min_coord + metrics.offset


def cursor_geometry(
    cursor: Cursor, mut layout: BrokenParagraph, size: Float32
) -> BoundingBox:
    var found = line_for_cursor(layout, cursor.index(), cursor.affinity())
    if not found:
        return BoundingBox.default()
    var line_result = found.value()
    var line = line_result[1]
    var metrics = line.metrics()
    var y = line_vertical_bounds(metrics)
    var width = size if isfinite(size) and size > 0.0 else 0.0
    var x = _caret_x_on_line(layout, line, cursor.index())
    x = clamp_post_pill_caret_x(layout, line, cursor.index(), x, width, metrics)
    return BoundingBox.new(x, y[0], x + width, y[1])


def _caret_x_on_line(
    mut layout: BrokenParagraph, mut line: LineView, at: Int
) -> Float32:
    var r = line.text_range()
    var x = primary_x_on_line(line, line_is_rtl(layout, r[0], r[0] <= r[1]), at)
    var pill = _pill_edge(layout, line, at)
    if pill:
        x = pill.value()
    return x


def _pill_edge(
    mut layout: BrokenParagraph, mut line: LineView, at: Int
) -> Optional[Float32]:
    var ids = List[UInt64]()
    for i in range(len(layout.shaped.inline_boxes)):
        var box = layout.shaped.inline_boxes[i].inline_box
        if box.index == at and box.id & PILL_BOX != 0:
            ids.append(box.id)
    if len(ids) == 0:
        return None
    var leading = Optional[InlineBoxView]()
    var items = line.items()
    while True:
        var next = items.next()
        if not next:
            break
        match next.value():
            case PositionedItem.InlineBox(var box):
                var matches = False
                for id in ids:
                    if id == box.id:
                        matches = True
                        break
                if matches and box.id & UInt64(1) != 0:
                    return Optional[Float32](box.x + box.width)
                elif matches and not leading:
                    leading = Optional[InlineBoxView](box)
            case _:
                pass
    if leading:
        return Optional[Float32](leading.value().x)
    return None


def _explicit_break_start(
    mut layout: BrokenParagraph, line: LineView
) -> Optional[Int]:
    var r = line.text_range()
    if line.break_reason() != BreakReason.Explicit or r[1] <= r[0]:
        return None
    var cluster = cluster_at_byte(layout, r[1] - 1)
    if cluster:
        return Optional[Int](cluster.value().text_range()[0])
    return Optional[Int](r[1] - 1)


def _is_after_pill_on_line(
    mut layout: BrokenParagraph, mut line: LineView, at: Int
) -> Bool:
    var found = False
    var trail_idx = 0
    var items = line.items()
    while True:
        var next = items.next()
        if not next:
            break
        match next.value():
            case PositionedItem.InlineBox(var item):
                if (
                    item.id & PILL_BOX != 0
                    and item.id & PILL_BARE == 0
                    and item.id & UInt64(1) != 0
                ):
                    for i in range(len(layout.shaped.inline_boxes)):
                        var box = layout.shaped.inline_boxes[i].inline_box
                        if box.id == item.id:
                            trail_idx = max(trail_idx, box.index)
                            found = True
                            break
            case _:
                pass
    if not found or at < trail_idx:
        return False
    var runs = line.runs()
    while True:
        var next = runs.next()
        if not next:
            break
        var run = next.value()
        var r = run.text_range()
        if r[0] < at and trail_idx < r[1]:
            var clusters = run.clusters()
            while True:
                var next_cluster = clusters.next()
                if not next_cluster:
                    break
                var cluster = next_cluster.value()
                var cr = cluster.text_range()
                if (
                    cr[0] >= trail_idx
                    and cr[1] <= at
                    and cluster.advance() > 0.0
                    and not cluster.is_space_or_nbsp()
                ):
                    return False
    return True


def clamp_post_pill_caret_x(
    mut layout: BrokenParagraph,
    mut line: LineView,
    at: Int,
    x: Float32,
    caret_width: Float32,
    metrics: LineMetrics,
) -> Float32:
    if (
        not layout.max_width
        or not isfinite(metrics.inline_max_coord)
        or metrics.inline_max_coord >= Float32(3.4028235e38) * 0.5
        or not _is_after_pill_on_line(layout, line, at)
    ):
        return x
    var wrap_anywhere = layout.shaped.span_overflow_wrap(UInt32(0))
    var r = line.text_range()
    var rtl = line_is_rtl(layout, r[0], r[0] <= r[1])
    if rtl:
        if (
            wrap_anywhere
            or metrics.min_coord + metrics.hanging_advance
            >= metrics.inline_min_coord - 0.5
        ) and x < metrics.inline_min_coord:
            return metrics.inline_min_coord
    elif (
        wrap_anywhere
        or metrics.min_coord + metrics.advance - metrics.hanging_advance
        <= metrics.inline_max_coord + 0.5
    ):
        var max_x = max(
            metrics.inline_max_coord - max(caret_width, Float32(1.0)),
            metrics.inline_min_coord,
        )
        if x > max_x:
            return max_x
    return x


def line_block_bounds(
    cursor: Cursor, mut layout: BrokenParagraph
) -> Optional[Tuple[Float32, Float32]]:
    var found = line_for_cursor(layout, cursor.index(), cursor.affinity())
    if not found:
        return None
    var metrics = found.value()[1].metrics()
    return Optional[Tuple[Float32, Float32]](
        (metrics.block_min_coord, metrics.block_max_coord)
    )


def _line_for_offset_in(
    layout: BrokenParagraph, start: Int, end: Int, offset: Float32
) -> Int:
    if start >= end or offset != offset:
        return -1
    var first = layout.lines[start]
    if offset < first.top:
        return start
    var lo = start
    var hi = end
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if layout.lines[mid].bottom <= offset:
            lo = mid + 1
        else:
            hi = mid
    if lo >= end:
        return -1
    var record = layout.lines[lo]
    if offset < record.top and lo > start:
        var previous = layout.lines[lo - 1]
        if offset - previous.bottom <= record.top - offset:
            return lo - 1
    return lo


def line_for_offset(mut layout: BrokenParagraph, offset: Float32) -> Int:
    return _line_for_offset_in(layout, 0, len(layout.lines), offset)


def _cursor_from_line(
    mut layout: BrokenParagraph, line_index: Int, mut line: LineView, x: Float32
) -> Cursor:
    var r = line.text_range()
    var base_rtl = line_is_rtl(layout, r[0], r[0] <= r[1])
    var first_x = line.metrics().inline_min_coord + line.metrics().offset
    var last_x = first_x + line.metrics().advance
    var first_byte = r[0]
    var last_byte = r[1]
    if base_rtl:
        var tmp_x = first_x
        first_x = last_x
        last_x = tmp_x
    if x <= min(first_x, last_x):
        if base_rtl and line.break_reason() == BreakReason.Explicit:
            var newline = _explicit_break_start(layout, line)
            if newline:
                return Cursor(newline.value(), Affinity.Downstream)
        var byte = first_byte if not base_rtl else last_byte
        return Cursor(byte, trailing_affinity(layout, line, line_index, byte))
    if x >= max(first_x, last_x):
        if not base_rtl and line.break_reason() == BreakReason.Explicit:
            var newline = _explicit_break_start(layout, line)
            if newline:
                return Cursor(newline.value(), Affinity.Downstream)
        var byte = last_byte if not base_rtl else first_byte
        return Cursor(byte, trailing_affinity(layout, line, line_index, byte))
    var bytes = List[Int]()
    var clusters = line.visual_clusters()
    while True:
        var next = clusters.next()
        if not next:
            break
        var item = next.value()
        if item.cluster.is_hard_line_break():
            continue
        var cluster_range = item.cluster.text_range()
        bytes.append(cluster_range[0])
        bytes.append(cluster_range[1])
    for i in range(1, len(bytes)):
        var value = bytes[i]
        var j = i
        while j > 0 and bytes[j - 1] > value:
            bytes[j] = bytes[j - 1]
            j -= 1
        bytes[j] = value
    var stops = List[Tuple[Int, Float32]]()
    var previous = -1
    for byte in bytes:
        if byte == previous:
            continue
        previous = byte
        var px = primary_x_on_line(line, base_rtl, byte)
        var insert_at = len(stops)
        for i in range(len(stops)):
            if px < stops[i][1] or (
                px == stops[i][1]
                and (byte > stops[i][0] if base_rtl else byte < stops[i][0])
            ):
                insert_at = i
                break
        stops.append((byte, px))
        var i = len(stops) - 1
        while i > insert_at:
            stops[i] = stops[i - 1]
            i -= 1
        stops[insert_at] = (byte, px)
    if len(stops) == 0:
        return Cursor(first_byte, Affinity.Downstream)
    var chosen = stops[0][0]
    if x >= stops[len(stops) - 1][1]:
        chosen = stops[len(stops) - 1][0]
    elif x > stops[0][1]:
        for i in range(1, len(stops)):
            if x <= stops[i][1]:
                chosen = (
                    stops[i - 1][0] if x - stops[i - 1][1]
                    <= (stops[i][1] - stops[i - 1][1]) * 0.5 else stops[i][0]
                )
                break
    if line.break_reason() == BreakReason.Explicit and chosen >= r[1]:
        var newline = _explicit_break_start(layout, line)
        if newline:
            return Cursor(newline.value(), Affinity.Downstream)
        return Cursor(r[1] - 1, Affinity.Downstream)
    var side = trailing_affinity(layout, line, line_index, chosen)
    if chosen == 0:
        side = Affinity.Downstream
    elif line_index + 1 == len(layout.lines) and chosen >= r[1]:
        side = Affinity.Upstream
    return Cursor(chosen, side)


def cursor_from_point(
    mut layout: BrokenParagraph, x: Float32, y: Float32
) -> Cursor:
    var count = len(layout.lines)
    if count == 0:
        return Cursor.from_byte_index(layout, 0, Affinity.Downstream)
    var safe_y = y if not (y != y) else 0.0
    var line_index = line_for_offset(layout, safe_y)
    if line_index < 0:
        line_index = (
            count - 1 if safe_y >= layout.lines[count - 1].bottom else 0
        )
    var line = get(layout, line_index)
    if not line:
        return Cursor.from_byte_index(layout, 0, Affinity.Downstream)
    var safe_x = x if not (x != x) else 0.0
    return _cursor_from_line(layout, line_index, line.value(), safe_x)


def cursor_from_point_in_lines(
    mut layout: BrokenParagraph,
    start: Int,
    end: Int,
    x: Float32,
    y: Float32,
) -> Cursor:
    var count = len(layout.lines)
    var lo = min(max(start, 0), count)
    var hi = min(max(end, lo), count)
    if lo >= hi:
        return Cursor.from_byte_index(layout, 0, Affinity.Downstream)
    var safe_y = y if y == y else 0.0
    var line_index = _line_for_offset_in(layout, lo, hi, safe_y)
    if line_index < 0:
        line_index = hi - 1 if safe_y >= layout.lines[hi - 1].bottom else lo
    var line = get(layout, line_index)
    if not line:
        return Cursor.from_byte_index(layout, 0, Affinity.Downstream)
    var safe_x = x if x == x else 0.0
    return _cursor_from_line(layout, line_index, line.value(), safe_x)


def cluster_start_at_point(
    mut layout: BrokenParagraph, x: Float32, y: Float32
) -> Optional[Int]:
    if not isfinite(x) or not isfinite(y):
        return None
    if len(layout.lines) == 0:
        return None
    var line_index = line_for_offset(layout, y)
    if line_index < 0:
        line_index = (
            len(layout.lines) - 1 if y
            >= layout.lines[len(layout.lines) - 1].bottom else 0
        )
    var maybe_line = get(layout, line_index)
    if not maybe_line:
        return None
    var line = maybe_line.value()
    var r = line.text_range()
    if not line_has_mixed_dir(line, line_is_rtl(layout, r[0], r[0] <= r[1])):
        return None
    var clusters = line.visual_clusters()
    while True:
        var next = clusters.next()
        if not next:
            break
        var item = next.value()
        if (
            not item.cluster.is_hard_line_break()
            and x >= item.x0
            and x <= item.x1
        ):
            return Optional[Int](item.cluster.text_range()[0])
    return None


def line_edge_with_affinity(
    mut layout: BrokenParagraph, byte: Int, side: Affinity, at_end: Bool
) -> Tuple[Int, Affinity]:
    var found = line_for_cursor(layout, byte, side)
    if not found:
        return (byte, Affinity.Downstream)
    var index = found.value()[0]
    var line = found.value()[1]
    var r = line.text_range()
    if r[0] > r[1]:
        return (byte, Affinity.Downstream)
    if not at_end:
        return (r[0], Affinity.Downstream)
    if line.break_reason() == BreakReason.Explicit and r[1] > r[0]:
        var newline = _explicit_break_start(layout, line)
        if newline:
            return (newline.value(), Affinity.Downstream)
        return (r[1] - 1, Affinity.Downstream)
    return (r[1], trailing_affinity(layout, line, index, r[1]))


def line_edge(mut layout: BrokenParagraph, byte: Int, at_end: Bool) -> Int:
    return line_edge_with_affinity(layout, byte, Affinity.Downstream, at_end)[0]


def move_line(
    mut layout: BrokenParagraph,
    byte: Int,
    down: Bool,
    goal_x: Optional[Float32],
) -> Optional[Tuple[Int, Float32]]:
    var found = line_for_cursor(layout, byte, Affinity.Downstream)
    if not found:
        return None
    var line_index = found.value()[0]
    var current_line = found.value()[1]
    var last = len(layout.lines) - 1
    if down and line_index >= last:
        return None
    var x: Float32
    if goal_x and isfinite(goal_x.value()):
        x = goal_x.value()
    else:
        var at = byte
        if len(layout.shaped.inline_boxes) != 0:
            at = Cursor.from_byte_index(
                layout, byte, Affinity.Downstream
            ).index()
        x = _caret_x_on_line(layout, current_line, at)
    if not down and line_index == 0:
        return Optional[Tuple[Int, Float32]]((0, x))
    var target_index = line_index + 1 if down else line_index - 1
    var target = get(layout, target_index)
    if not target:
        return None
    var hit = _cursor_from_line(layout, target_index, target.value(), x)
    return Optional[Tuple[Int, Float32]]((hit.index(), x))


def move_line_strict(
    mut layout: BrokenParagraph,
    byte: Int,
    side: Affinity,
    down: Bool,
    goal_x: Optional[Float32],
) -> Optional[Tuple[Int, Affinity, Float32]]:
    var found = line_for_cursor(layout, byte, side)
    if not found:
        return None
    var line_index = found.value()[0]
    if (not down and line_index == 0) or (
        down and line_index + 1 >= len(layout.lines)
    ):
        return None
    var current_line = found.value()[1]
    var x: Float32
    if goal_x and isfinite(goal_x.value()):
        x = goal_x.value()
    else:
        var at = byte
        if len(layout.shaped.inline_boxes) != 0:
            at = Cursor.from_byte_index(layout, byte, side).index()
        x = _caret_x_on_line(layout, current_line, at)
    var target_index = line_index + 1 if down else line_index - 1
    var target = get(layout, target_index)
    if not target:
        return None
    var hit = _cursor_from_line(layout, target_index, target.value(), x)
    return Optional[Tuple[Int, Affinity, Float32]](
        (hit.index(), hit.affinity(), x)
    )
