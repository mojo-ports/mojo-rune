# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/pill_chips.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pill range lookup and per-line glyph summaries used by chip layout."""

from std.collections import List, Optional
from std.math import abs, isfinite
from rune_core.color import Color
from rune_motion.playback import AnimPlayback
from rune_motion.rate import AnimRate
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.views.mod import InlineBoxView, LineView, PositionedItem, get
from rune_text_types.tt_pill import PillChip
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_span import PILL_BOX, PillMetrics, pill_index
from rune_libm.libm_bits import roundf


comptime LINEAR_SCAN_MAX: Int = 8


@fieldwise_init
struct PillChipPaint(Copyable, ImplicitlyCopyable):
    """Paint data emitted for a pill chip before renderer-owned decoration wrapping."""
    var index: Int
    var x: Float32
    var y: Float32
    var width: Float32
    var height: Float32
    var box_y0: Float32
    var box_y1: Float32
    var color: Color
    var radius: Float32
    var ring: Optional[Tuple[Color, Float32]]
    var byte: UInt32
    var start_byte: UInt32
    var end_byte: UInt32
    var line_index: UInt32


@fieldwise_init
struct PillIcon(Copyable, ImplicitlyCopyable):
    """Monochrome leading pill icon positioned in device pixels."""
    var icon: Icon
    var px: UInt32
    var at: Tuple[Float32, Float32]
    var fg: Optional[Color]
    var rate: Optional[AnimRate]
    var playback: Optional[AnimPlayback]
    var start: UInt32


@fieldwise_init
struct PillChipImage[P: Copyable & Deinitable](Copyable):
    """Leading image output kept generic so rune-image remains a 47.10 integration concern."""
    var pixels: Self.P
    var size: Float32
    var at: Tuple[Float32, Float32]
    var start: UInt32


def within_line_work_budget(
    mut layout: BrokenParagraph, start: Int, end: Int, pill_count: Int
) -> Bool:
    var budget = pill_count
    for li in range(start, end):
        var maybe_line = get(layout, li)
        if not maybe_line:
            continue
        var cost = maybe_line.value().len() + 1
        if cost >= budget:
            return False
        budget -= cost
    return True


@fieldwise_init
struct RunSummary(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int
    var max_end: Int
    var ascent: Float32
    var descent: Float32
    var x0: Float32
    var x1: Float32


struct LineRunCache(Movable):
    var runs: List[RunSummary]
    var loaded: Bool
    var indexed: Bool

    def __init__(out self):
        self.runs = List[RunSummary]()
        self.loaded = False
        self.indexed = False

    def reset(mut self):
        self.loaded = False
        self.indexed = False

    def load(mut self, runs: List[RunSummary], sorted: Bool):
        self.runs = runs.copy()
        self.loaded = True
        self.indexed = sorted

    def load_line(mut self, line: LineView, sort_unsorted: Bool):
        self.runs.clear()
        var sorted = True
        var prev_start = 0
        var max_end = 0
        var items = line.items()
        var item = items.next()
        while item:
            match item.value():
                case PositionedItem.GlyphRun(gr):
                    var run = gr.run()
                    var range = run.text_range()
                    var metrics = run.font_metrics()
                    var x0 = gr.offset()
                    var x1 = x0 + gr.advance()
                    if range[0] < prev_start:
                        sorted = False
                    prev_start = range[0]
                    max_end = max(max_end, range[1])
                    self.runs.append(
                        RunSummary(
                            range[0], range[1], max_end, metrics.ascent,
                            abs(metrics.descent), x0, x1,
                        )
                    )
                case _:
                    pass
            item = items.next()
        self.loaded = True
        self.indexed = sorted
        if sort_unsorted:
            self.ensure_indexed()

    def ensure_indexed(mut self):
        if self.indexed or len(self.runs) <= LINEAR_SCAN_MAX:
            return
        # This is the small-sort path used for the usually short sequence of bidi runs.
        for i in range(1, len(self.runs)):
            var j = i
            while j > 0 and self.runs[j].start < self.runs[j - 1].start:
                var tmp = self.runs[j]
                self.runs[j] = self.runs[j - 1]
                self.runs[j - 1] = tmp
                j -= 1
        var max_end = 0
        for i in range(len(self.runs)):
            max_end = max(max_end, self.runs[i].end)
            self.runs[i].max_end = max_end
        self.indexed = True

    def query(
        self, start: Int, end: Int
    ) -> Tuple[Float32, Float32, Float32, Float32]:
        var asc: Float32 = 0.0
        var desc: Float32 = 0.0
        var x0 = Float32.max_finite
        var x1 = -Float32.max_finite
        var lo = 0
        if self.indexed and len(self.runs) > LINEAR_SCAN_MAX:
            while lo < len(self.runs) and self.runs[lo].max_end <= start:
                lo += 1
        for i in range(lo, len(self.runs)):
            var r = self.runs[i]
            if self.indexed and len(self.runs) > LINEAR_SCAN_MAX and r.start >= end:
                break
            if r.start < end and start < r.end:
                asc = max(asc, r.ascent)
                desc = max(desc, r.descent)
                x0 = min(x0, r.x0)
                x1 = max(x1, r.x1)
        return (asc, desc, x0, x1)


enum PillStraddleKind(Copyable, ImplicitlyCopyable):
    case Uninit
    case Empty
    case Linear
    case SortedDisjoint
    case SortedOverlapping


struct PillStraddle(Movable):
    var kind: PillStraddleKind
    var max_ends: List[UInt32]

    def __init__(out self):
        self.kind = PillStraddleKind.Uninit
        self.max_ends = List[UInt32]()

    @staticmethod
    def build[P: Copyable & Deinitable](pills: List[PillChip[P]]) -> PillStraddle:
        var result = PillStraddle()
        var disjoint = True
        var has_non_bare = False
        var prev_start = UInt32(0)
        var prev_end = UInt32(0)
        for i in range(len(pills)):
            var p = pills[i].copy()
            if p.start < prev_start:
                result.kind = PillStraddleKind.Linear
                return result^
            prev_start = p.start
            if p.start < prev_end or p.end < p.start:
                disjoint = False
            prev_end = max(prev_end, p.end)
            if not p.bare and p.start < p.end:
                has_non_bare = True
        if not has_non_bare:
            result.kind = PillStraddleKind.Empty
            return result^
        if disjoint:
            result.kind = PillStraddleKind.SortedDisjoint
            return result^
        var cur = UInt32(0)
        for i in range(len(pills)):
            var p = pills[i].copy()
            if not p.bare and p.start < p.end:
                cur = max(cur, p.end)
            result.max_ends.append(cur)
        result.kind = PillStraddleKind.SortedOverlapping
        return result^

    def matches_at[P: Copyable & Deinitable](
        mut self, pills: List[PillChip[P]], pos: Int, remaining: Int
    ) -> List[Int]:
        if self.kind == PillStraddleKind.Uninit:
            if remaining <= 1 or len(pills) <= LINEAR_SCAN_MAX:
                self.kind = PillStraddleKind.Linear
            else:
                var built = PillStraddle.build(pills)
                self.kind = built.kind
                self.max_ends = built.max_ends.copy()
        var out = List[Int]()
        if self.kind == PillStraddleKind.Empty:
            return out^
        if self.kind == PillStraddleKind.Linear:
            for i in range(len(pills)):
                var p = pills[i].copy()
                if not p.bare and Int(p.start) < pos and pos < Int(p.end):
                    out.append(i)
            return out^
        var lo = 0
        if self.kind == PillStraddleKind.SortedOverlapping:
            while lo < len(self.max_ends) and Int(self.max_ends[lo]) <= pos:
                lo += 1
        else:
            while lo < len(pills) and Int(pills[lo].end) <= pos:
                lo += 1
        for i in range(lo, len(pills)):
            var p = pills[i].copy()
            if Int(p.start) >= pos:
                break
            if not p.bare and pos < Int(p.end):
                out.append(i)
        return out^


def has_lead(
    leads: List[Tuple[Int, Optional[Int]]],
    mut seen: List[Int],
    mut seen_built: Bool,
    pill_idx: Int,
) -> Tuple[Bool, Bool]:
    if len(leads) == 0:
        return (False, seen_built)
    if len(leads) <= LINEAR_SCAN_MAX:
        for i in range(len(leads)):
            if leads[i][0] == pill_idx:
                return (True, seen_built)
        return (False, seen_built)
    if not seen_built:
        seen.clear()
        for i in range(len(leads)):
            seen.append(leads[i][0])
        seen_built = True
    for i in range(len(seen)):
        if seen[i] == pill_idx:
            return (True, seen_built)
    return (False, seen_built)


def _pill_chips_into[P: Copyable & Deinitable](
    mut layout: BrokenParagraph,
    lines_start: Int,
    lines_end: Int,
    pills: List[PillChip[P]],
    size: Float32,
    scale: Float32,
    origin: Tuple[Float32, Float32],
    bg: Color,
    mut out: List[PillChipPaint],
    mut icons: List[PillIcon],
    mut images: List[PillChipImage[P]],
    collect_images: Bool,
):
    """Append renderer-neutral paint data for visible pills in a visual-line window."""
    var end_line = min(lines_end, len(layout.lines))
    if lines_start >= end_line or len(pills) == 0:
        return
    if not within_line_work_budget(layout, lines_start, end_line, len(pills)):
        var all_bare = True
        for i in range(len(pills)):
            if not pills[i].bare:
                all_bare = False
                break
        if all_bare:
            return

    var pm = PillMetrics.new(size)
    var straddle = PillStraddle()
    var seen = List[Int]()
    for li in range(lines_start, end_line):
        var maybe_line = get(layout, li)
        if not maybe_line:
            continue
        var line = maybe_line.value()
        var boxes = List[InlineBoxView]()
        var starts = List[Tuple[Int, Optional[Int]]]()
        var has_trail = False
        var non_bare_count = 0
        var items = line.items()
        var item = items.next()
        while item:
            match item.value():
                case PositionedItem.InlineBox(b):
                    if b.id & PILL_BOX != 0:
                        var box_index = len(boxes)
                        boxes.append(b)
                        if b.id & 1 == 0:
                            var idx = pill_index(b.id)
                            starts.append((idx, Optional[Int](box_index)))
                            if idx >= 0 and idx < len(pills) and not pills[idx].bare:
                                non_bare_count += 1
                        else:
                            has_trail = True
                case _:
                    pass
            item = items.next()

        var text_range = line.text_range()
        if text_range[0] > 0:
            var seen_built = False
            var found = straddle.matches_at(pills, text_range[0], end_line - li)
            for n in range(len(found)):
                var idx = found[n]
                var lead_result = has_lead(starts, seen, seen_built, idx)
                seen_built = lead_result[1]
                if not lead_result[0]:
                    starts.append((idx, Optional[Int]()))
                    non_bare_count += 1

        if non_bare_count == 0:
            continue
        var runs = LineRunCache()
        runs.load_line(line, non_bare_count > LINEAR_SCAN_MAX)
        var metrics = line.metrics()
        var line_end = metrics.inline_min_coord + metrics.offset + metrics.advance - metrics.hanging_advance
        for si in range(len(starts)):
            var start = starts[si]
            var idx = start[0]
            if idx < 0 or idx >= len(pills):
                continue
            var pill = pills[idx].copy()
            if pill.bare:
                continue
            var lead = Optional[InlineBoxView]()
            if start[1]:
                lead = Optional[InlineBoxView](boxes[start[1].value()])
            var id = PILL_BOX | (UInt64(idx) << 1)
            var trail = Optional[InlineBoxView]()
            if has_trail:
                for bi in range(len(boxes)):
                    if boxes[bi].id == (id | 1):
                        trail = Optional[InlineBoxView](boxes[bi])
                        break
            var queried = runs.query(Int(pill.start), Int(pill.end))
            var asc = queried[0]
            var desc = queried[1]
            var glyph_x0 = queried[2]
            var glyph_x1 = queried[3]
            var chip_pm = pill.metrics(pm)
            var margin = chip_pm.margin * scale
            var pad = chip_pm.pad * scale
            var base = origin[1] + metrics.baseline
            var top: Float32
            var bottom: Float32
            var x0: Float32
            var x1: Float32
            var rtl_lead = False
            if not lead:
                if glyph_x0 > glyph_x1:
                    continue
                x1 = glyph_x1 + pad
                if trail and abs(trail.value().x - glyph_x1) < 1.0:
                    x1 = trail.value().x + trail.value().width - min(margin, trail.value().width)
                elif not trail:
                    x1 = line_end
                x0 = min(glyph_x0, metrics.inline_min_coord + metrics.offset)
                top = roundf(base - asc - 1.0 * scale)
                bottom = roundf(base + desc + 1.0 * scale)
            else:
                var lead_box = lead.value()
                var lead_margin = min(margin, lead_box.width)
                rtl_lead = glyph_x0 <= glyph_x1 and abs(lead_box.x - glyph_x1) < 1.0
                if glyph_x0 <= glyph_x1:
                    if rtl_lead:
                        x0 = glyph_x0 - pad
                    else:
                        x0 = max(glyph_x0 - (lead_box.width - lead_margin), lead_box.x + lead_margin)
                    if trail and abs(trail.value().x - glyph_x1) < 1.0:
                        x1 = trail.value().x + trail.value().width - min(margin, trail.value().width)
                    elif rtl_lead:
                        x1 = lead_box.x + lead_box.width - lead_margin
                    elif not trail:
                        x1 = line_end
                    else:
                        x1 = glyph_x1 + pad
                else:
                    x0 = lead_box.x + lead_margin
                    if trail:
                        x1 = trail.value().x + trail.value().width - min(margin, trail.value().width)
                    else:
                        x1 = line_end
                if asc == 0.0:
                    asc = size * scale * 0.95
                    desc = size * scale * 0.25
                top = roundf(base - asc - 1.0 * scale)
                bottom = roundf(base + desc + 1.0 * scale)
            var rect_x = roundf(origin[0] + x0)
            var rect_w = roundf(max(x1 - x0, 0.0))
            var rect_h = bottom - top
            if rect_w <= 0.0 or rect_h <= 0.0:
                continue
            var line_y0 = origin[1] + min(metrics.block_min_coord, metrics.content_block_min_coord)
            var line_y1 = origin[1] + max(metrics.block_max_coord, metrics.content_block_max_coord)
            var box_y0 = min(line_y0, top)
            var box_y1 = max(line_y1, top + rect_h)
            var radius_pt = Float32(5.0)
            if pill.radius:
                var radius_value = pill.radius.value()
                radius_pt = radius_value if isfinite(radius_value) and radius_value > 0.0 else Float32(0.0)
            var radius = min(radius_pt * scale, min(rect_w, rect_h) * 0.5)
            var ring = Optional[Tuple[Color, Float32]]()
            if pill.ring:
                var ring_value = pill.ring.value()
                if ring_value[1] > 0.0 and isfinite(ring_value[1]):
                    ring = Optional[Tuple[Color, Float32]]((ring_value[0], ring_value[1] * scale))
            var byte_end = min(text_range[1], Int(pill.end))
            var byte = UInt32(byte_end - 1) if byte_end > 0 else UInt32(0)
            var start_byte = UInt32(min(max(text_range[0], Int(pill.start)), Int(pill.end)))
            var end_byte = UInt32(max(min(text_range[1], Int(pill.end)), Int(start_byte)))
            var color = pill.bg.value() if pill.bg else bg
            out.append(
                PillChipPaint(
                    idx, rect_x, top, rect_w, rect_h, box_y0, box_y1,
                    color, radius, ring, byte, start_byte, end_byte, UInt32(li),
                )
            )
            if start[1] and pill.has_lead_visual():
                var px = max(roundf(chip_pm.icon * scale), Float32(1.0))
                var ix = rect_x + pad
                if rtl_lead:
                    ix = rect_x + rect_w - pad - px
                var at = (roundf(ix), roundf((top + bottom - px) * 0.5))
                if pill.image:
                    if collect_images:
                        images.append(
                            PillChipImage[P](
                                pill.image.value().copy(), px, at, pill.start
                            )
                        )
                elif pill.icon:
                    icons.append(
                        PillIcon(
                            pill.icon.value(), UInt32(px), at, pill.fg,
                            pill.icon_anim_rate, pill.icon_playback, pill.start,
                        )
                    )


def pill_chips[P: Copyable & Deinitable](
    mut layout: BrokenParagraph,
    pills: List[PillChip[P]],
    size: Float32,
    scale: Float32,
    origin: Tuple[Float32, Float32],
    bg: Color,
    mut out: List[PillChipPaint],
    mut icons: List[PillIcon],
):
    var images = List[PillChipImage[P]]()
    _pill_chips_into(layout, 0, len(layout.lines), pills, size, scale, origin, bg, out, icons, images, False)


def pill_chips_with_images[P: Copyable & Deinitable](
    mut layout: BrokenParagraph,
    pills: List[PillChip[P]],
    size: Float32,
    scale: Float32,
    origin: Tuple[Float32, Float32],
    bg: Color,
    mut out: List[PillChipPaint],
    mut icons: List[PillIcon],
    mut images: List[PillChipImage[P]],
):
    _pill_chips_into(layout, 0, len(layout.lines), pills, size, scale, origin, bg, out, icons, images, True)


def pill_chips_with_images_in_lines[P: Copyable & Deinitable](
    mut layout: BrokenParagraph,
    lines_start: Int,
    lines_end: Int,
    pills: List[PillChip[P]],
    size: Float32,
    scale: Float32,
    origin: Tuple[Float32, Float32],
    bg: Color,
    mut out: List[PillChipPaint],
    mut icons: List[PillIcon],
    mut images: List[PillChipImage[P]],
):
    _pill_chips_into(layout, lines_start, lines_end, pills, size, scale, origin, bg, out, icons, images, True)


def pill_chip_boxes[P: Copyable & Deinitable](
    mut layout: BrokenParagraph,
    lines_start: Int,
    lines_end: Int,
    pills: List[PillChip[P]],
    size: Float32,
    scale: Float32,
    origin: Tuple[Float32, Float32],
    mut out: List[Tuple[Int, Tuple[Float32, Float32, Float32, Float32]]],
):
    """Append visible non-bare chip bounds for a line window, in device pixels."""
    var paint = List[PillChipPaint]()
    var icons = List[PillIcon]()
    var images = List[PillChipImage[P]]()
    _pill_chips_into(
        layout, lines_start, lines_end, pills, size, scale, origin,
        Color.BLACK(), paint, icons, images, False,
    )
    for i in range(len(paint)):
        var p = paint[i]
        out.append((p.index, (p.x, p.box_y0, p.x + p.width, p.box_y1)))


def bare_icons_in_lines[P: Copyable & Deinitable](
    mut layout: BrokenParagraph,
    lines_start: Int,
    lines_end: Int,
    pills: List[PillChip[P]],
    scale: Float32,
    origin: Tuple[Float32, Float32],
    mut out: List[Tuple[Int, Tuple[Float32, Float32], Tuple[Float32, Float32]]],
):
    """Append the positioned square boxes for bare icons inside a line window."""
    var end_line = min(lines_end, len(layout.lines))
    if lines_start >= end_line or len(pills) == 0 or len(layout.shaped.inline_boxes) == 0:
        return
    if not within_line_work_budget(layout, lines_start, end_line, len(pills)):
        var any_bare = False
        for i in range(len(pills)):
            if pills[i].bare:
                any_bare = True
                break
        if not any_bare:
            return
    var runs = LineRunCache()
    for li in range(lines_start, end_line):
        var maybe_line = get(layout, li)
        if not maybe_line:
            continue
        var line = maybe_line.value()
        runs.reset()
        var baseline = Optional[Float32]()
        var queries = 0
        var items = line.items()
        var item = items.next()
        while item:
            match item.value():
                case PositionedItem.InlineBox(b):
                    if b.id & PILL_BOX == 0 or b.id & 1 == 1:
                        item = items.next()
                        continue
                    var idx = pill_index(b.id)
                    if idx < 0 or idx >= len(pills):
                        item = items.next()
                        continue
                    var pill = pills[idx].copy()
                    if not pill.bare:
                        item = items.next()
                        continue
                    var bare = pill.bare.value().copy()
                    if bare.replace:
                        out.append((idx, (origin[0] + b.x, origin[1] + b.y), (b.width, b.height)))
                        item = items.next()
                        continue
                    if not runs.loaded:
                        runs.load_line(line, False)
                    queries += 1
                    if queries == LINEAR_SCAN_MAX + 1:
                        runs.ensure_indexed()
                    var run = runs.query(Int(pill.start), Int(pill.end))
                    var asc = run[0]
                    var desc = run[1]
                    var glyph_x1 = run[3]
                    var px = max(roundf(bare.size * scale), Float32(1.0))
                    if asc == 0.0:
                        asc = px * 0.95
                        desc = px * 0.25
                    if not baseline:
                        baseline = Optional[Float32](line.metrics().baseline)
                    var y = origin[1] + baseline.value() + (desc - asc) * 0.5 - px * 0.5
                    var x = b.x + b.width - px if abs(b.x - glyph_x1) < 1.0 else b.x
                    out.append((idx, (roundf(origin[0] + x), roundf(y)), (px, px)))
                case _:
                    pass
            item = items.next()


def bare_icons[P: Copyable & Deinitable](
    mut layout: BrokenParagraph,
    pills: List[PillChip[P]],
    scale: Float32,
    origin: Tuple[Float32, Float32],
    mut out: List[Tuple[Int, Tuple[Float32, Float32], Tuple[Float32, Float32]]],
):
    bare_icons_in_lines(layout, 0, len(layout.lines), pills, scale, origin, out)
