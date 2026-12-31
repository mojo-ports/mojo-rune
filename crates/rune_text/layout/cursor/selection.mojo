# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/cursor/selection.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Selection range boxes and visual caret stop helpers."""

from std.collections import Dict, List, Optional
from std.math import isfinite

from rune_core.text import Affinity
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.views.mod import LineView, get
from rune_text.layout.cursor.mod import (
    line_is_rtl,
    line_vertical_bounds,
    primary_x_on_line,
    snap_to_line_cluster,
    trailing_affinity,
)
from rune_text.shared_types_47_1 import (
    CachedBoxLine,
    for_each_pill_box,
    for_each_pill_box_with_lookup,
    PillBoxLookup,
    RangeBoxCache,
    line_for_cursor,
    range_boxes_into as shared_range_boxes_into,
)
from rune_text_types.engine_types import BoundingBox, FontMetrics


def clamp_adjacent_line_overlaps(
    mut layout: BrokenParagraph,
    mut rects: List[Tuple[BoundingBox, UInt]],
):
    if len(rects) < 2:
        return
    var prev_start = 0
    var prev_end = 1
    while prev_end < len(rects) and rects[prev_end][1] == rects[prev_start][1]:
        prev_end += 1
    while prev_end < len(rects):
        var curr_start = prev_end
        var curr_line = rects[curr_start][1]
        var curr_end = curr_start + 1
        while curr_end < len(rects) and rects[curr_end][1] == curr_line:
            curr_end += 1
        var prev_line = rects[prev_start][1]
        if curr_line > prev_line:
            var prev_min = Float64.max
            var prev_max = -Float64.max
            for idx in range(prev_start, prev_end):
                prev_min = min(prev_min, Float64(rects[idx][0].y0))
                prev_max = max(prev_max, Float64(rects[idx][0].y1))
            var curr_min = Float64.max
            var curr_max = -Float64.max
            for idx in range(curr_start, curr_end):
                curr_min = min(curr_min, Float64(rects[idx][0].y0))
                curr_max = max(curr_max, Float64(rects[idx][0].y1))
            if prev_max > curr_min:
                var seam: Float64
                var maybe_curr = get(layout, Int(curr_line))
                if maybe_curr:
                    var proposed = Float64(
                        maybe_curr.value().metrics().block_min_coord
                    )
                    if (
                        isfinite(proposed)
                        and proposed > prev_min
                        and proposed < curr_max
                    ):
                        seam = proposed
                    else:
                        seam = 0.5 * (prev_max + curr_min)
                else:
                    seam = 0.5 * (prev_max + curr_min)
                var split = Float32(seam)
                for idx in range(prev_start, prev_end):
                    var box = rects[idx][0]
                    box.y1 = max(box.y0, min(box.y1, split))
                    rects[idx] = (box, rects[idx][1])
                for idx in range(curr_start, curr_end):
                    var box = rects[idx][0]
                    box.y0 = min(box.y1, max(box.y0, split))
                    rects[idx] = (box, rects[idx][1])
        prev_start = curr_start
        prev_end = curr_end


def range_boxes_into(
    mut layout: BrokenParagraph,
    a: Int,
    b: Int,
    pill_boxes: Bool,
    mut rects: List[Tuple[BoundingBox, UInt]],
    mut intervals: List[Tuple[Float64, Float64, Float64, Float64]],
):
    range_boxes_unclamped_into(layout, a, b, pill_boxes, rects, intervals)
    clamp_adjacent_line_overlaps(layout, rects)


def range_boxes_unclamped_into(
    mut layout: BrokenParagraph,
    a: Int,
    b: Int,
    pill_boxes: Bool,
    mut rects: List[Tuple[BoundingBox, UInt]],
    mut intervals: List[Tuple[Float64, Float64, Float64, Float64]],
):
    shared_range_boxes_into(layout, a, b, pill_boxes, rects, intervals)


def range_boxes(
    mut layout: BrokenParagraph, a: Int, b: Int, pill_boxes: Bool
) -> List[Tuple[BoundingBox, UInt]]:
    var rects = List[Tuple[BoundingBox, UInt]]()
    var intervals = List[Tuple[Float64, Float64, Float64, Float64]]()
    range_boxes_into(layout, a, b, pill_boxes, rects, intervals)
    return rects^


def range_boxes_unclamped(
    mut layout: BrokenParagraph, a: Int, b: Int, pill_boxes: Bool
) -> List[Tuple[BoundingBox, UInt]]:
    var rects = List[Tuple[BoundingBox, UInt]]()
    var intervals = List[Tuple[Float64, Float64, Float64, Float64]]()
    range_boxes_unclamped_into(layout, a, b, pill_boxes, rects, intervals)
    return rects^


def font_newline_width(metrics: FontMetrics) -> Float64:
    return (Float64(metrics.ascent) + Float64(metrics.descent)) * 0.25


def newline_width(mut line: LineView, fallback: Float32) -> Float64:
    var runs = line.runs()
    var width = Optional[Float64]()
    while True:
        var next = runs.next()
        if not next:
            break
        width = Optional[Float64](font_newline_width(next.value().metrics()))
    if width:
        return width.value()
    return Float64(fallback)


def clear_and_cap(mut cache: RangeBoxCache, max_entries: Int):
    # Dict does not expose or control capacity. Clear all retained entries and scratch.
    _ = max_entries
    cache.lines.clear()
    cache.pill_lookups.clear()
    cache.intervals.clear()


def new_range_box_cache() -> RangeBoxCache:
    return RangeBoxCache(
        Dict[Tuple[UInt, UInt], CachedBoxLine](),
        Dict[UInt, Optional[PillBoxLookup]](),
        List[Tuple[Float64, Float64, Float64, Float64]](),
    )


def range_boxes_cached_into(
    mut cache: RangeBoxCache,
    mut layout: BrokenParagraph,
    para_index: UInt,
    a: Int,
    b: Int,
    pill_boxes: Bool,
    mut rects: List[Tuple[BoundingBox, UInt]],
):
    rects.clear()
    if a < 0 or b < 0:
        range_boxes_into(layout, a, b, pill_boxes, rects, cache.intervals)
        return
    var query = UInt64(a) * UInt64(0x9E3779B185EBCA87)
    query ^= UInt64(b) * UInt64(0xC2B2AE3D27D4EB4F)
    query ^= UInt64(pill_boxes)
    var key = (para_index, UInt(query))
    var old = cache.lines.get(key)
    if old:
        var saved = old.value().copy()
        var bounds = saved.newline
        if (
            bounds
            and bounds.value()[0] == UInt(a)
            and bounds.value()[1] == Float64(b)
            and bounds.value()[2] == Float64(pill_boxes)
        ):
            var count = len(saved.clusters)
            for i in range(count):
                var item = saved.clusters[i]
                var vertical = saved.replaced_images[i]
                rects.append(
                    (
                        BoundingBox.new(
                            Float32(item[1]),
                            Float32(vertical[5]),
                            Float32(item[2]),
                            Float32(vertical[6]),
                        ),
                        item[0],
                    )
                )
            return
    range_boxes_into(layout, a, b, pill_boxes, rects, cache.intervals)
    var clusters = List[Tuple[UInt, Float64, Float64]]()
    var replaced = List[
        Tuple[UInt, UInt, UInt, Float64, Float64, Float64, Float64]
    ]()
    for i in range(len(rects)):
        var box = rects[i][0]
        clusters.append((rects[i][1], Float64(box.x0), Float64(box.x1)))
        replaced.append(
            (
                UInt(i),
                UInt(i + 1),
                UInt(i + 1),
                0.0,
                0.0,
                Float64(box.y0),
                Float64(box.y1),
            )
        )
    var query_bounds = Optional[Tuple[UInt, Float64, Float64]](
        (UInt(a), Float64(b), Float64(pill_boxes))
    )
    var saved_line = CachedBoxLine(
        clusters^,
        replaced^,
        query_bounds,
        0.0,
        0.0,
        0.0,
        0.0,
    )
    cache.lines[key] = saved_line^


def _insert_stop(mut stops: List[Tuple[Int, Float32]], byte: Int, x: Float32):
    var at = len(stops)
    for i in range(len(stops)):
        if stops[i][0] == byte:
            return
        if byte < stops[i][0]:
            at = i
            break
    stops.append((byte, x))
    var i = len(stops) - 1
    while i > at:
        stops[i] = stops[i - 1]
        i -= 1
    stops[at] = (byte, x)


def line_stops(mut line: LineView, base_rtl: Bool) -> List[Tuple[Int, Float32]]:
    var bytes = List[Int]()
    var clusters = line.visual_clusters()
    while True:
        var next = clusters.next()
        if not next:
            break
        var item = next.value()
        if item.cluster.is_hard_line_break():
            continue
        var r = item.cluster.text_range()
        bytes.append(r[0])
        bytes.append(r[1])
    if len(bytes) == 0:
        var metrics = line.metrics()
        return [
            (line.text_range()[0], metrics.inline_min_coord + metrics.offset)
        ]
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
        _insert_stop(stops, byte, primary_x_on_line(line, base_rtl, byte))
    for i in range(1, len(stops)):
        var value = stops[i]
        var j = i
        while j > 0:
            var before = stops[j - 1]
            var move = value[1] < before[1] or (
                value[1] == before[1]
                and (value[0] > before[0] if base_rtl else value[0] < before[0])
            )
            if not move:
                break
            stops[j] = before
            j -= 1
        stops[j] = value
    return stops^


def visual_step(
    mut layout: BrokenParagraph,
    at: Int,
    side: Affinity,
    right: Bool,
    word: Bool,
) -> Optional[Tuple[Int, Affinity]]:
    var found = line_for_cursor(layout, at, side)
    if not found:
        return None
    var index = found.value()[0]
    var line = found.value()[1]
    var r = line.text_range()
    var base_rtl = line_is_rtl(layout, r[0], r[0] <= r[1])
    var stops = line_stops(line, base_rtl)
    if len(stops) < 2:
        return None
    var snapped = snap_to_line_cluster(line, at)
    var pos = -1
    for i in range(len(stops)):
        if stops[i][0] == snapped:
            pos = i
            break
    if pos < 0:
        return None
    if not right and pos == 0:
        return None
    if right and pos + 1 >= len(stops):
        return None
    var target = pos + 1 if right else pos - 1
    if word:
        var clusters = List[Tuple[Bool, Bool, Bool]]()
        var iter = line.visual_clusters()
        while True:
            var next = iter.next()
            if not next:
                break
            var cl = next.value().cluster
            if not cl.is_hard_line_break():
                clusters.append(
                    (cl.is_rtl(), cl.is_word_boundary(), cl.is_space_or_nbsp())
                )
        if len(clusters) + 1 == len(stops):
            if right:
                while target + 1 < len(stops) and target > 0:
                    var left = clusters[target - 1]
                    var next = clusters[target]
                    var hit = (left[0] and left[1] and not left[2]) or (
                        not left[0] and next[1] and not next[2]
                    )
                    if hit:
                        break
                    target += 1
            else:
                while target > 0:
                    var left = clusters[target - 1]
                    var next = clusters[target]
                    var hit = (
                        left[0]
                        and left[1]
                        and (left[2] or (next[1] and not next[2]))
                    ) or (not left[0] and next[1] and not next[2])
                    if hit:
                        break
                    target -= 1
    var byte = stops[target][0]
    return Optional[Tuple[Int, Affinity]](
        (byte, trailing_affinity(layout, line, index, byte))
    )


def space_ahead(
    mut layout: BrokenParagraph, at: Int, side: Affinity, right: Bool
) -> Bool:
    var found = line_for_cursor(layout, at, side)
    if not found:
        return False
    var line = found.value()[1]
    var r = line.text_range()
    var base_rtl = line_is_rtl(layout, r[0], r[0] <= r[1])
    var stops = line_stops(line, base_rtl)
    var snapped = snap_to_line_cluster(line, at)
    var pos = -1
    for i in range(len(stops)):
        if stops[i][0] == snapped:
            pos = i
            break
    if pos < 0:
        return False
    var target = pos if right else pos - 1
    if target < 0:
        return False
    var idx = 0
    var clusters = line.visual_clusters()
    while True:
        var next = clusters.next()
        if not next:
            return False
        var cl = next.value().cluster
        if cl.is_hard_line_break():
            continue
        if idx == target:
            return cl.is_space_or_nbsp() and cl.is_rtl() != right
        idx += 1
