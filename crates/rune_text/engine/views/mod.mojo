# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/views/mod.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Small line, run, and cluster views over a live BrokenParagraph.

Views keep an untracked pointer to their owner, like NodeRef in rune-a11y. The caller must keep
the paragraph alive and unmoved while a view or iterator is in use. Iterator values expose `next`
methods because Mojo does not support storing the Rust borrowed Iterator adapters here.
"""
from std.collections import List, Optional

from rune_text.engine.breaker.mod import (
    BrokenParagraph,
    GlyphSliceRecord,
    LineExtra,
    LineRecord,
    VisualItem,
)
from rune_text.engine.shaped.mod import (
    Glyph,
    ShapedCluster,
    ShapedFace,
    ShapedInlineBox,
    ShapedParagraph,
    ShapedRun,
)
from rune_text.engine.spans import (
    SPAN_FLAG_VA_BOTTOM,
    SPAN_FLAG_VA_TOP,
    SpanStyleMetrics,
)
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import (
    BidiLevel,
    BreakReason,
    FontMetrics,
    InlineBoxKind,
)
from rune_text_types.tt_locale import Synthesis


def _broken_ptr(
    mut broken: BrokenParagraph,
) -> Pointer[BrokenParagraph, MutUntrackedOrigin]:
    return Pointer(to=broken).unsafe_origin_cast[MutUntrackedOrigin]()


def _range_advance(
    shaped: ShapedParagraph, start: Int, end: Int, j_amt: Float32, j_end: UInt32
) -> Float32:
    var total = Float32(0.0)
    var ci = start
    var total_clusters = len(shaped.clusters)
    while ci < end:
        if shaped.clusters[ci].is_ligature_cont():
            total += shaped.clusters[ci].advance
            ci += 1
            continue
        var atom_end = ci + 1
        while (
            atom_end < total_clusters
            and shaped.clusters[atom_end].is_ligature_cont()
        ):
            atom_end += 1
        if atom_end <= end:
            total += shaped.atom_raw_advance(ci, atom_end)
            if (
                j_amt != 0.0
                and shaped.clusters[ci].is_space_or_nbsp()
                and UInt32(atom_end) <= j_end
            ):
                total += j_amt
            ci = atom_end
        else:
            for i in range(ci, end):
                total += shaped.clusters[i].advance
            if (
                j_amt != 0.0
                and shaped.clusters[ci].is_space_or_nbsp()
                and UInt32(atom_end) <= j_end
            ):
                total += j_amt
            ci = end
    return total


def cluster_justify_extra(
    shaped: ShapedParagraph, ci: Int, j_amt: Float32, j_end: UInt32
) -> Float32:
    if j_amt == 0.0:
        return 0.0
    var c = shaped.clusters[ci]
    if not c.is_space_or_nbsp() or c.is_ligature_cont():
        return 0.0
    var atom_end = ci + 1
    while (
        atom_end < len(shaped.clusters)
        and shaped.clusters[atom_end].is_ligature_cont()
    ):
        atom_end += 1
    return j_amt if UInt32(atom_end) <= j_end else 0.0


@fieldwise_init
struct LineMetrics(Copyable, ImplicitlyCopyable):
    var ascent: Float32
    var descent: Float32
    var leading: Float32
    var line_height: Float32
    var baseline: Float32
    var offset: Float32
    var advance: Float32
    var trailing_whitespace: Float32
    var min_coord: Float32
    var max_coord: Float32
    var block_min_coord: Float32
    var block_max_coord: Float32
    var content_block_min_coord: Float32
    var content_block_max_coord: Float32
    var inline_min_coord: Float32
    var inline_max_coord: Float32
    var indent: Float32
    var hanging_advance: Float32


struct LineView(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var line_index: Int

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        line_index: Int,
    ):
        self.broken = broken
        self.line_index = line_index

    def index(self) -> Int:
        return self.line_index

    def len(self) -> Int:
        var bounds = self.broken[].line_item_range(self.line_index)
        return bounds[1] - bounds[0]

    def is_empty(self) -> Bool:
        return self.len() == 0

    def record(self) -> LineRecord:
        return self.broken[].lines[self.line_index]

    def extra(self) -> Optional[LineExtra]:
        var rec = self.record()
        var p = rec.extra_pos(
            UInt32(self.line_index), self.broken[].line_extras
        )
        if p:
            return Optional[LineExtra](self.broken[].line_extras[p.value()])
        return None

    def top(self) -> Float32:
        return self.record().top

    def baseline(self) -> Float32:
        return self.record().baseline

    def bottom(self) -> Float32:
        return self.record().bottom

    def advance(self) -> Float32:
        return self.record().advance

    def offset(self) -> Float32:
        var ex = self.extra()
        return ex.value().offset if ex else 0.0

    def inline_min_coord(self) -> Float32:
        var ex = self.extra()
        return ex.value().inline_min_coord if ex else 0.0

    def indent(self) -> Float32:
        var ex = self.extra()
        return ex.value().indent if ex else 0.0

    def hanging_advance(self) -> Float32:
        var ex = self.extra()
        return ex.value().hanging_advance if ex else 0.0

    def line_height(self) -> Float32:
        var ex = self.extra()
        return ex.value().line_height if ex else self.bottom() - self.top()

    def break_reason(self) -> BreakReason:
        return self.record().break_reason()

    def metrics(self) -> LineMetrics:
        var rec = self.record()
        var ex = self.extra()
        var offset = ex.value().offset if ex else 0.0
        var indent = ex.value().indent if ex else 0.0
        var hanging = ex.value().hanging_advance if ex else 0.0
        var inline_min = ex.value().inline_min_coord if ex else 0.0
        var inline_max = (
            ex.value()
            .inline_max_coord if ex else self.broken[]
            .max_width.value() if self.broken[]
            .max_width else self.broken[]
            .width
        )
        var line_height = ex.value().line_height if ex else rec.bottom - rec.top
        var content_top = ex.value().content_top if ex else rec.top
        var content_bottom = ex.value().content_bottom if ex else rec.bottom
        var ascent = rec.baseline - content_top
        var descent = content_bottom - rec.baseline
        var min_coord = inline_min + offset
        return LineMetrics(
            ascent,
            descent,
            line_height - ascent - descent,
            line_height,
            rec.baseline,
            offset,
            rec.advance,
            hanging,
            min_coord,
            min_coord + rec.advance,
            rec.top,
            rec.bottom,
            content_top,
            content_bottom,
            inline_min,
            inline_max,
            indent,
            hanging,
        )

    def text_range(self) -> Tuple[Int, Int]:
        var rec = self.record()
        return (Int(rec.byte_start), Int(rec.byte_end))

    def items(self) -> LineItems:
        var bounds = self.broken[].line_item_range(self.line_index)
        return LineItems(
            self.broken,
            self.line_index,
            bounds[0],
            bounds[1],
            self.inline_min_coord() + self.offset(),
            self.baseline(),
        )

    def runs(self) -> LineRuns:
        var bounds = self.broken[].line_item_range(self.line_index)
        var ex = self.extra()
        var x_origin = (
            ex.value().inline_min_coord + ex.value().offset if ex else 0.0
        )
        var j_amt = ex.value().justify_per_gap if ex else 0.0
        var j_end = ex.value().justify_end_cluster if ex else UInt32(
            0xFFFF_FFFF
        )
        return LineRuns(
            self.broken,
            self.line_index,
            bounds[0],
            bounds[0],
            bounds[1],
            x_origin,
            j_amt,
            j_end,
        )

    def glyph_runs(self) -> LineGlyphRuns:
        var bounds = self.broken[].line_item_range(self.line_index)
        return LineGlyphRuns(self.broken, self.line_index, bounds[0], bounds[1])

    def visual_clusters(self) -> LineVisualClusters:
        var bounds = self.broken[].line_item_range(self.line_index)
        var ex = self.extra()
        var x_origin = (
            ex.value().inline_min_coord + ex.value().offset if ex else 0.0
        )
        var j_amt = ex.value().justify_per_gap if ex else 0.0
        var j_end = ex.value().justify_end_cluster if ex else UInt32(
            0xFFFF_FFFF
        )
        return LineVisualClusters(
            self.broken,
            bounds[0],
            bounds[1],
            x_origin,
            j_amt,
            j_end,
            0,
            BidiLevel(0),
            0,
            0,
        )


@fieldwise_init
struct InlineBoxView(Copyable, ImplicitlyCopyable):
    var x: Float32
    var y: Float32
    var width: Float32
    var height: Float32
    var id: UInt64
    var index: Int
    var kind: InlineBoxKind
    var bidi_level: BidiLevel
    var box_data: ShapedInlineBox


union PositionedItem(Copyable, ImplicitlyCopyable):
    case GlyphRun(GlyphRunView)
    case InlineBox(InlineBoxView)


struct LineItems(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var line_index: Int
    var abs_cur: Int
    var abs_end: Int
    var x_origin: Float32
    var baseline: Float32

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        line_index: Int,
        abs_cur: Int,
        abs_end: Int,
        x_origin: Float32,
        baseline: Float32,
    ):
        self.broken = broken
        self.line_index = line_index
        self.abs_cur = abs_cur
        self.abs_end = abs_end
        self.x_origin = x_origin
        self.baseline = baseline

    def next(mut self) -> Optional[PositionedItem]:
        if self.abs_cur >= self.abs_end:
            return None
        var abs_idx = self.abs_cur
        self.abs_cur += 1
        var rel_pos = (
            abs_idx - self.broken[].line_item_range(self.line_index)[0]
        )
        var item = self.broken[].items[abs_idx]
        if item.is_inline_box():
            var sb = self.broken[].shaped.inline_boxes[Int(item.index)]
            var j_shift = justify_shift_at_byte(
                self.broken, self.line_index, sb.inline_box.index
            ) if sb.inline_box.is_transparent_overlay() else justify_shift_before_pos(
                self.broken, self.line_index, rel_pos
            )
            return Optional[PositionedItem](
                PositionedItem.InlineBox(
                    InlineBoxView(
                        self.x_origin + item.x + j_shift,
                        self.baseline - sb.baseline_offset - sb.ascent,
                        sb.inline_box.width,
                        sb.inline_box.height,
                        sb.inline_box.id,
                        sb.inline_box.index,
                        sb.inline_box.kind,
                        item.bidi_level(),
                        sb,
                    )
                )
            )
        var sl = self.broken[].glyph_slices[Int(item.index)]
        return Optional[PositionedItem](
            PositionedItem.GlyphRun(
                GlyphRunView(
                    self.broken,
                    self.line_index,
                    rel_pos,
                    item,
                    sl.run_index,
                    sl.cluster_start,
                    sl.cluster_end,
                )
            )
        )


struct LineGlyphRuns(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var line_index: Int
    var abs_cur: Int
    var abs_end: Int

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        line_index: Int,
        abs_cur: Int,
        abs_end: Int,
    ):
        self.broken = broken
        self.line_index = line_index
        self.abs_cur = abs_cur
        self.abs_end = abs_end

    def next(mut self) -> Optional[GlyphRunView]:
        while self.abs_cur < self.abs_end:
            var abs_idx = self.abs_cur
            self.abs_cur += 1
            var item = self.broken[].items[abs_idx]
            if item.is_inline_box():
                continue
            var sl = self.broken[].glyph_slices[Int(item.index)]
            return Optional[GlyphRunView](
                GlyphRunView(
                    self.broken,
                    self.line_index,
                    abs_idx - self.broken[].line_item_range(self.line_index)[0],
                    item,
                    sl.run_index,
                    sl.cluster_start,
                    sl.cluster_end,
                )
            )
        return None


@fieldwise_init
struct VisualClusterItem(Copyable, ImplicitlyCopyable):
    var cluster: ClusterView
    var x0: Float32
    var x1: Float32


struct GlyphRunView(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var line_index: Int
    var item_pos: Int
    var item: VisualItem
    var run_index: UInt32
    var slice_start: UInt32
    var slice_end: UInt32

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        line_index: Int,
        item_pos: Int,
        item: VisualItem,
        run_index: UInt32,
        slice_start: UInt32,
        slice_end: UInt32,
    ):
        self.broken = broken
        self.line_index = line_index
        self.item_pos = item_pos
        self.item = item
        self.run_index = run_index
        self.slice_start = slice_start
        self.slice_end = slice_end

    def run(self) -> RunView:
        var bounds = self.broken[].line_item_range(self.line_index)
        var ex = self.line_extra()
        var x_origin = (
            ex.value().inline_min_coord + ex.value().offset if ex else 0.0
        )
        var j_amt = ex.value().justify_per_gap if ex else 0.0
        var j_end = ex.value().justify_end_cluster if ex else UInt32(
            0xFFFF_FFFF
        )
        var my_level = self.item.bidi_level()
        var first_rel = self.item_pos
        var cs = self.slice_start
        var ce = self.slice_end
        while first_rel > 0:
            var prev = self.broken[].items[bounds[0] + first_rel - 1]
            if prev.is_inline_box() or prev.bidi_level() != my_level:
                break
            var sl = self.broken[].glyph_slices[Int(prev.index)]
            if sl.run_index != self.run_index:
                break
            first_rel -= 1
            cs = min(cs, sl.cluster_start)
            ce = max(ce, sl.cluster_end)
        var next_abs = bounds[0] + self.item_pos + 1
        while next_abs < bounds[1]:
            var next_item = self.broken[].items[next_abs]
            if next_item.is_inline_box() or next_item.bidi_level() != my_level:
                break
            var sl = self.broken[].glyph_slices[Int(next_item.index)]
            if sl.run_index != self.run_index:
                break
            cs = min(cs, sl.cluster_start)
            ce = max(ce, sl.cluster_end)
            next_abs += 1
        var first_item = self.broken[].items[bounds[0] + first_rel]
        var j_shift = justify_shift_before_pos(
            self.broken, self.line_index, first_rel
        )
        return RunView(
            self.broken,
            Int(self.run_index),
            Int(cs),
            Int(ce),
            x_origin + first_item.x + j_shift,
            my_level,
            j_amt,
            j_end,
        )

    def index(self) -> Int:
        return self.item_pos

    def raw_run_index(self) -> UInt32:
        return self.run_index

    def bidi_level(self) -> BidiLevel:
        return self.item.bidi_level()

    def is_rtl(self) -> Bool:
        return self.item.bidi_level().is_rtl()

    def font_size(self) -> Float32:
        return self.broken[].shaped.runs[Int(self.run_index)].font_size

    def metrics(self) -> FontMetrics:
        var r = self.broken[].shaped.runs[Int(self.run_index)]
        return self.broken[].shaped.font_metrics[Int(r.metrics_index)]

    def face_ptr(self) -> Pointer[ShapedFace, MutUntrackedOrigin]:
        var r = self.broken[].shaped.runs[Int(self.run_index)]
        return Pointer(
            to=self.broken[].shaped.faces[Int(r.face_id)]
        ).unsafe_origin_cast[MutUntrackedOrigin]()

    def face(self) -> Pointer[ShapedFace, MutUntrackedOrigin]:
        return self.face_ptr()

    def font(self) -> Pointer[ShapedFace, MutUntrackedOrigin]:
        return self.face_ptr()

    def normalized_coords(self) -> List[Int16]:
        return _run_coords(self.broken[].shaped, Int(self.run_index))

    def text_range(self) -> Tuple[Int, Int]:
        if self.slice_start >= self.slice_end:
            var r = self.broken[].shaped.runs[Int(self.run_index)]
            return (Int(r.byte_start), Int(r.byte_end))
        var s = self.broken[].shaped.clusters[Int(self.slice_start)].byte_start
        var e = self.broken[].shaped.cluster_byte_range(
            Int(self.slice_end) - 1
        )[1]
        return (Int(s), Int(e))

    def line_extra(self) -> Optional[LineExtra]:
        return LineView(self.broken, self.line_index).extra()

    def style_index(self) -> UInt32:
        if self.slice_start < self.slice_end:
            return self.broken[].shaped.cluster_style_index(
                Int(self.run_index), Int(self.slice_start)
            )
        if Int(self.run_index) < len(self.broken[].shaped.run_style_indices):
            return self.broken[].shaped.run_style_indices[Int(self.run_index)]
        return 0

    def span_id(self) -> UInt32:
        return self.broken[].shaped.caller_span_id(self.style_index())

    def offset(self) -> Float32:
        var ex = self.line_extra()
        var x_origin = (
            ex.value().inline_min_coord + ex.value().offset if ex else 0.0
        )
        return (
            x_origin
            + self.item.x
            + justify_shift_before_pos(
                self.broken, self.line_index, self.item_pos
            )
        )

    def baseline(self) -> Float32:
        var rec = self.broken[].lines[self.line_index]
        var si = Int(self.style_index())
        var sf = self.broken[].shaped.span_flags[si] if si < len(
            self.broken[].shaped.span_flags
        ) else UInt8(0)
        var m = (
            self.broken[].shaped.span_metrics[si] if si
            < len(
                self.broken[].shaped.span_metrics
            ) else SpanStyleMetrics.default()
        )
        if (sf & SPAN_FLAG_VA_TOP) != 0:
            return rec.top + m.over
        if (sf & SPAN_FLAG_VA_BOTTOM) != 0:
            return rec.bottom - m.under
        return rec.baseline - m.baseline_offset

    def mono_shift_px(self) -> Float32:
        return self.broken[].shaped.runs[Int(self.run_index)].mono_shift_px

    def synth_bold(self) -> Bool:
        return self.broken[].shaped.runs[Int(self.run_index)].synth_bold

    def advance(self) -> Float32:
        var ex = self.line_extra()
        var j_amt = ex.value().justify_per_gap if ex else 0.0
        var j_end = ex.value().justify_end_cluster if ex else UInt32(
            0xFFFF_FFFF
        )
        if j_amt == 0.0:
            return self.item.advance
        return _range_advance(
            self.broken[].shaped,
            Int(self.slice_start),
            Int(self.slice_end),
            j_amt,
            j_end,
        )

    def clusters(self) -> ClusterViews:
        var ex = self.line_extra()
        var j_amt = ex.value().justify_per_gap if ex else 0.0
        var j_end = ex.value().justify_end_cluster if ex else UInt32(
            0xFFFF_FFFF
        )
        return ClusterViews(
            self.broken,
            Int(self.run_index),
            self.item.bidi_level(),
            Int(self.slice_start),
            Int(self.slice_end),
            j_amt,
            j_end,
        )

    def visual_clusters(self) -> VisualRunClusters:
        var ex = self.line_extra()
        var j_amt = ex.value().justify_per_gap if ex else 0.0
        var j_end = ex.value().justify_end_cluster if ex else UInt32(
            0xFFFF_FFFF
        )
        return VisualRunClusters(
            self.broken,
            Int(self.run_index),
            self.item.bidi_level(),
            Int(self.slice_start),
            Int(self.slice_end),
            j_amt,
            j_end,
        )

    def glyphs(self) -> RunGlyphs:
        var ex = self.line_extra()
        var j_amt = ex.value().justify_per_gap if ex else 0.0
        var j_end = ex.value().justify_end_cluster if ex else UInt32(
            0xFFFF_FFFF
        )
        var run_end = Int(
            self.broken[].shaped.runs[Int(self.run_index)].cluster_end
        )
        return RunGlyphs(
            self.broken,
            self.is_rtl(),
            run_end,
            Int(self.slice_start),
            Int(self.slice_end),
            j_amt,
            j_end,
            0,
            0,
            0.0,
        )

    def positioned_glyphs(self) -> PositionedRunGlyphs:
        var ex = self.line_extra()
        var j_amt = ex.value().justify_per_gap if ex else 0.0
        var j_end = ex.value().justify_end_cluster if ex else UInt32(
            0xFFFF_FFFF
        )
        var start = Int(self.slice_start)
        var end = Int(self.slice_end)
        var run_end = Int(
            self.broken[].shaped.runs[Int(self.run_index)].cluster_end
        )
        var cursor = end if self.is_rtl() else start
        return PositionedRunGlyphs(
            self.broken,
            self.is_rtl(),
            start,
            end,
            run_end,
            cursor,
            self.offset(),
            self.baseline(),
            j_amt,
            j_end,
            0,
            0,
            0.0,
            0.0,
            False,
        )


struct RunView(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var run_index: Int
    var cluster_start: Int
    var cluster_end: Int
    var offset_value: Float32
    var bidi: BidiLevel
    var j_amt: Float32
    var j_end: UInt32

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        run_index: Int,
        cluster_start: Int,
        cluster_end: Int,
        offset_value: Float32,
        bidi: BidiLevel,
        j_amt: Float32,
        j_end: UInt32,
    ):
        self.broken = broken
        self.run_index = run_index
        self.cluster_start = cluster_start
        self.cluster_end = cluster_end
        self.offset_value = offset_value
        self.bidi = bidi
        self.j_amt = j_amt
        self.j_end = j_end

    def index(self) -> Int:
        return self.run_index

    def raw(self) -> ShapedRun:
        return self.broken[].shaped.runs[self.run_index]

    def offset(self) -> Float32:
        return self.offset_value

    def byte_range(self) -> Tuple[Int, Int]:
        if self.cluster_start >= self.cluster_end:
            var r = self.raw()
            return (Int(r.byte_start), Int(r.byte_end))
        var s = self.broken[].shaped.clusters[self.cluster_start].byte_start
        var e = self.broken[].shaped.cluster_byte_range(self.cluster_end - 1)[1]
        return (Int(s), Int(e))

    def text_range(self) -> Tuple[Int, Int]:
        return self.byte_range()

    def font_size(self) -> Float32:
        return self.raw().font_size

    def bidi_level(self) -> BidiLevel:
        return self.bidi

    def is_rtl(self) -> Bool:
        return self.bidi.is_rtl()

    def advance(self) -> Float32:
        return _range_advance(
            self.broken[].shaped,
            self.cluster_start,
            self.cluster_end,
            self.j_amt,
            self.j_end,
        )

    def face_ptr(self) -> Pointer[ShapedFace, MutUntrackedOrigin]:
        var r = self.raw()
        return Pointer(
            to=self.broken[].shaped.faces[Int(r.face_id)]
        ).unsafe_origin_cast[MutUntrackedOrigin]()

    def face(self) -> Pointer[ShapedFace, MutUntrackedOrigin]:
        return self.face_ptr()

    def font(self) -> Pointer[ShapedFace, MutUntrackedOrigin]:
        return self.face_ptr()

    def metrics(self) -> FontMetrics:
        return self.broken[].shaped.font_metrics[Int(self.raw().metrics_index)]

    def font_metrics(self) -> FontMetrics:
        return self.metrics()

    def synthesis(self) -> Synthesis:
        return self.face_ptr()[].synthesis

    def normalized_coords(self) -> List[Int16]:
        return _run_coords(self.broken[].shaped, self.run_index)

    def clusters(self) -> ClusterViews:
        return ClusterViews(
            self.broken,
            self.run_index,
            self.bidi,
            self.cluster_start,
            self.cluster_end,
            self.j_amt,
            self.j_end,
        )

    def visual_clusters(self) -> VisualRunClusters:
        return VisualRunClusters(
            self.broken,
            self.run_index,
            self.bidi,
            self.cluster_start,
            self.cluster_end,
            self.j_amt,
            self.j_end,
        )


def _run_coords(shaped: ShapedParagraph, run_index: Int) -> List[Int16]:
    var out = List[Int16]()
    var run = shaped.runs[run_index]
    var start = Int(run.coords_start)
    var count = Int(run.coords_len)
    if start == 0xFFFF and shaped.rare:
        for entry in shaped.rare.value().large_run_coords:
            if Int(entry[0]) == run_index:
                start = Int(entry[1])
                count = Int(entry[2])
                break
    for i in range(start, min(start + count, len(shaped.normalized_coords))):
        out.append(shaped.normalized_coords[i])
    return out^


struct ClusterView(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var run_index: Int
    var cluster_index: Int
    var bidi: BidiLevel
    var j_amt: Float32
    var j_end: UInt32

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        run_index: Int,
        cluster_index: Int,
        bidi: BidiLevel,
        j_amt: Float32,
        j_end: UInt32,
    ):
        self.broken = broken
        self.run_index = run_index
        self.cluster_index = cluster_index
        self.bidi = bidi
        self.j_amt = j_amt
        self.j_end = j_end

    def raw(self) -> ShapedCluster:
        return self.broken[].shaped.clusters[self.cluster_index]

    def run(self) -> RunView:
        var r = self.broken[].shaped.runs[self.run_index]
        return RunView(
            self.broken,
            self.run_index,
            Int(r.cluster_start),
            Int(r.cluster_end),
            0.0,
            self.bidi,
            self.j_amt,
            self.j_end,
        )

    def byte_range(self) -> Tuple[Int, Int]:
        var r = self.broken[].shaped.cluster_byte_range(self.cluster_index)
        return (Int(r[0]), Int(r[1]))

    def text_range(self) -> Tuple[Int, Int]:
        return self.byte_range()

    def advance(self) -> Float32:
        return self.raw().advance + cluster_justify_extra(
            self.broken[].shaped, self.cluster_index, self.j_amt, self.j_end
        )

    def is_rtl(self) -> Bool:
        return self.bidi.is_rtl()

    def is_ltr(self) -> Bool:
        return not self.is_rtl()

    def whitespace(self) -> Whitespace:
        return self.raw().whitespace()

    def is_whitespace(self) -> Bool:
        return self.raw().whitespace().is_whitespace()

    def is_hard_line_break(self) -> Bool:
        return self.raw().is_hard_line_break()

    def is_space_or_nbsp(self) -> Bool:
        return self.raw().is_space_or_nbsp()

    def is_soft_wrap_before(self) -> Bool:
        return self.raw().is_soft_wrap_before()

    def is_word_boundary(self) -> Bool:
        return self.raw().is_word_boundary()

    def is_ligature_cont(self) -> Bool:
        return self.raw().is_ligature_cont()

    def is_ligature_continuation(self) -> Bool:
        return self.is_ligature_cont()

    def is_ligature_start(self) -> Bool:
        var next = self.cluster_index + 1
        return (
            not self.is_ligature_cont()
            and next < len(self.broken[].shaped.clusters)
            and self.broken[].shaped.clusters[next].is_ligature_cont()
        )

    def glyph_len(self) -> Int:
        return self.broken[].shaped.cluster_glyph_len(self.cluster_index)

    def style_index(self) -> UInt32:
        return self.broken[].shaped.cluster_style_index(
            self.run_index, self.cluster_index
        )

    def span_id(self) -> UInt32:
        return self.broken[].shaped.caller_span_id(self.style_index())

    def glyphs(self) -> ClusterGlyphs:
        var c = self.raw()
        var j_extra = cluster_justify_extra(
            self.broken[].shaped, self.cluster_index, self.j_amt, self.j_end
        )
        if c.is_ligature_cont():
            return ClusterGlyphs(self.broken, False, c, 0, 0, 0.0)
        if c.is_inline_glyph():
            var atom_end = self.cluster_index + 1
            while (
                atom_end < len(self.broken[].shaped.clusters)
                and self.broken[].shaped.clusters[atom_end].is_ligature_cont()
            ):
                atom_end += 1
            return ClusterGlyphs(
                self.broken,
                True,
                c,
                0,
                0,
                self.broken[].shaped.atom_raw_advance(
                    self.cluster_index, atom_end
                )
                + j_extra,
            )
        var start = Int(c.glyph_data)
        return ClusterGlyphs(
            self.broken, False, c, start, start + self.glyph_len(), j_extra
        )


def line(mut broken: BrokenParagraph, index: Int) -> Optional[LineView]:
    if index < 0 or index >= len(broken.lines):
        return None
    return Optional[LineView](LineView(_broken_ptr(broken), index))


def get(mut broken: BrokenParagraph, index: Int) -> Optional[LineView]:
    return line(broken, index)


def lines(mut broken: BrokenParagraph) -> LineViews:
    return LineViews(_broken_ptr(broken), 0, len(broken.lines))


def line_at_y(mut broken: BrokenParagraph, y: Float32) -> Optional[LineView]:
    if len(broken.lines) == 0:
        return None
    var lo = 0
    var hi = len(broken.lines)
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if broken.lines[mid].bottom <= y:
            lo = mid + 1
        else:
            hi = mid
    return Optional[LineView](
        LineView(_broken_ptr(broken), min(lo, len(broken.lines) - 1))
    )


def line_at_byte(
    mut broken: BrokenParagraph, byte_offset: Int
) -> Optional[LineView]:
    if len(broken.lines) == 0:
        return None
    var lo = 0
    var hi = len(broken.lines)
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if Int(broken.lines[mid].byte_end) <= byte_offset:
            lo = mid + 1
        else:
            hi = mid
    return Optional[LineView](
        LineView(_broken_ptr(broken), min(lo, len(broken.lines) - 1))
    )


def cluster_at_byte(
    mut broken: BrokenParagraph, byte_offset: Int
) -> Optional[ClusterView]:
    ref shaped = broken.shaped
    if len(shaped.clusters) == 0:
        return None
    var lo = 0
    var hi = len(shaped.clusters)
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if Int(shaped.cluster_byte_range(mid)[1]) <= byte_offset:
            lo = mid + 1
        else:
            hi = mid
    var ci = min(lo, len(shaped.clusters) - 1)
    var run_idx = 0
    while (
        run_idx < len(shaped.runs)
        and Int(shaped.runs[run_idx].cluster_end) <= ci
    ):
        run_idx += 1
    var ri = min(run_idx, max(len(shaped.runs) - 1, 0))
    var level = shaped.base_level
    if len(shaped.runs) > 0:
        level = shaped.runs[ri].bidi_level
    return Optional[ClusterView](
        ClusterView(
            _broken_ptr(broken), ri, ci, level, 0.0, UInt32(0xFFFF_FFFF)
        )
    )


struct LineViews(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var start: Int
    var end: Int

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        start: Int,
        end: Int,
    ):
        self.broken = broken
        self.start = start
        self.end = end

    def len(self) -> Int:
        return max(self.end - self.start, 0)

    def next(mut self) -> Optional[LineView]:
        if self.start >= self.end:
            return None
        var index = self.start
        self.start += 1
        return Optional[LineView](LineView(self.broken, index))

    def next_back(mut self) -> Optional[LineView]:
        if self.start >= self.end:
            return None
        self.end -= 1
        return Optional[LineView](LineView(self.broken, self.end))


struct ClusterViews(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var run_index: Int
    var bidi: BidiLevel
    var start: Int
    var end: Int
    var j_amt: Float32
    var j_end: UInt32

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        run_index: Int,
        bidi: BidiLevel,
        start: Int,
        end: Int,
        j_amt: Float32,
        j_end: UInt32,
    ):
        self.broken = broken
        self.run_index = run_index
        self.bidi = bidi
        self.start = start
        self.end = end
        self.j_amt = j_amt
        self.j_end = j_end

    def len(self) -> Int:
        return max(self.end - self.start, 0)

    def next(mut self) -> Optional[ClusterView]:
        if self.start >= self.end:
            return None
        var ci = self.start
        self.start += 1
        return Optional[ClusterView](
            ClusterView(
                self.broken,
                self.run_index,
                ci,
                self.bidi,
                self.j_amt,
                self.j_end,
            )
        )

    def next_back(mut self) -> Optional[ClusterView]:
        if self.start >= self.end:
            return None
        self.end -= 1
        return Optional[ClusterView](
            ClusterView(
                self.broken,
                self.run_index,
                self.end,
                self.bidi,
                self.j_amt,
                self.j_end,
            )
        )


struct LineRuns(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var line_index: Int
    var line_start: Int
    var abs_cur: Int
    var abs_end: Int
    var x_origin: Float32
    var j_amt: Float32
    var j_end: UInt32

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        line_index: Int,
        line_start: Int,
        abs_cur: Int,
        abs_end: Int,
        x_origin: Float32,
        j_amt: Float32,
        j_end: UInt32,
    ):
        self.broken = broken
        self.line_index = line_index
        self.line_start = line_start
        self.abs_cur = abs_cur
        self.abs_end = abs_end
        self.x_origin = x_origin
        self.j_amt = j_amt
        self.j_end = j_end

    def next(mut self) -> Optional[RunView]:
        while self.abs_cur < self.abs_end:
            var item = self.broken[].items[self.abs_cur]
            var first_rel = self.abs_cur - self.line_start
            self.abs_cur += 1
            if item.is_inline_box():
                continue
            var first_sl = self.broken[].glyph_slices[Int(item.index)]
            var run_idx = first_sl.run_index
            var item_level = item.bidi_level()
            var cs = first_sl.cluster_start
            var ce = first_sl.cluster_end
            while self.abs_cur < self.abs_end:
                var next_item = self.broken[].items[self.abs_cur]
                if (
                    next_item.is_inline_box()
                    or next_item.bidi_level() != item_level
                ):
                    break
                var next_sl = self.broken[].glyph_slices[Int(next_item.index)]
                if next_sl.run_index != run_idx:
                    break
                cs = min(cs, next_sl.cluster_start)
                ce = max(ce, next_sl.cluster_end)
                self.abs_cur += 1
            var shift = justify_shift_before_pos(
                self.broken, self.line_index, first_rel
            )
            return Optional[RunView](
                RunView(
                    self.broken,
                    Int(run_idx),
                    Int(cs),
                    Int(ce),
                    self.x_origin + item.x + shift,
                    item_level,
                    self.j_amt,
                    self.j_end,
                )
            )
        return None


struct LineVisualClusters(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var abs_cur: Int
    var abs_end: Int
    var x: Float32
    var j_amt: Float32
    var j_end: UInt32
    var run_index: Int
    var bidi_level: BidiLevel
    var cl_cur: Int
    var cl_end: Int

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        abs_cur: Int,
        abs_end: Int,
        x: Float32,
        j_amt: Float32,
        j_end: UInt32,
        run_index: Int,
        bidi_level: BidiLevel,
        cl_cur: Int,
        cl_end: Int,
    ):
        self.broken = broken
        self.abs_cur = abs_cur
        self.abs_end = abs_end
        self.x = x
        self.j_amt = j_amt
        self.j_end = j_end
        self.run_index = run_index
        self.bidi_level = bidi_level
        self.cl_cur = cl_cur
        self.cl_end = cl_end

    def next(mut self) -> Optional[VisualClusterItem]:
        while True:
            if self.cl_cur < self.cl_end:
                var ci = self.cl_cur
                if self.bidi_level.is_rtl():
                    self.cl_end -= 1
                    ci = self.cl_end
                else:
                    self.cl_cur += 1
                ref shaped = self.broken[].shaped
                var adv = shaped.clusters[ci].advance + cluster_justify_extra(
                    shaped, ci, self.j_amt, self.j_end
                )
                var x0 = self.x
                self.x += adv
                return Optional[VisualClusterItem](
                    VisualClusterItem(
                        ClusterView(
                            self.broken,
                            self.run_index,
                            ci,
                            self.bidi_level,
                            self.j_amt,
                            self.j_end,
                        ),
                        x0,
                        self.x,
                    )
                )
            if self.abs_cur >= self.abs_end:
                return None
            var item = self.broken[].items[self.abs_cur]
            self.abs_cur += 1
            if item.is_inline_box():
                self.x += item.advance
                continue
            var sl = self.broken[].glyph_slices[Int(item.index)]
            self.run_index = Int(sl.run_index)
            self.bidi_level = item.bidi_level()
            self.cl_cur = Int(sl.cluster_start)
            self.cl_end = Int(sl.cluster_end)


struct VisualRunClusters(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var run_index: Int
    var bidi_level: BidiLevel
    var start: Int
    var end: Int
    var j_amt: Float32
    var j_end: UInt32

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        run_index: Int,
        bidi_level: BidiLevel,
        start: Int,
        end: Int,
        j_amt: Float32,
        j_end: UInt32,
    ):
        self.broken = broken
        self.run_index = run_index
        self.bidi_level = bidi_level
        self.start = start
        self.end = end
        self.j_amt = j_amt
        self.j_end = j_end

    def next(mut self) -> Optional[ClusterView]:
        if self.start >= self.end:
            return None
        var ci = self.start
        if self.bidi_level.is_rtl():
            self.end -= 1
            ci = self.end
        else:
            self.start += 1
        return Optional[ClusterView](
            ClusterView(
                self.broken,
                self.run_index,
                ci,
                self.bidi_level,
                self.j_amt,
                self.j_end,
            )
        )


struct RunGlyphs(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var is_rtl: Bool
    var run_end: Int
    var cur_start: Int
    var cur_end: Int
    var j_amt: Float32
    var j_end: UInt32
    var sub_start: Int
    var sub_end: Int
    var sub_j_extra: Float32

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        is_rtl: Bool,
        run_end: Int,
        cur_start: Int,
        cur_end: Int,
        j_amt: Float32,
        j_end: UInt32,
        sub_start: Int,
        sub_end: Int,
        sub_j_extra: Float32,
    ):
        self.broken = broken
        self.is_rtl = is_rtl
        self.run_end = run_end
        self.cur_start = cur_start
        self.cur_end = cur_end
        self.j_amt = j_amt
        self.j_end = j_end
        self.sub_start = sub_start
        self.sub_end = sub_end
        self.sub_j_extra = sub_j_extra

    def next(mut self) -> Optional[Glyph]:
        while True:
            if self.sub_start < self.sub_end:
                var g = self.broken[].shaped.glyphs[self.sub_start]
                self.sub_start += 1
                var extra = (
                    self.sub_j_extra if self.sub_start == self.sub_end else 0.0
                )
                g.advance += extra
                return Optional[Glyph](g)
            if self.cur_start >= self.cur_end:
                return None
            var ci = self.cur_start
            if self.is_rtl:
                self.cur_end -= 1
                ci = self.cur_end
            else:
                self.cur_start += 1
            ref shaped = self.broken[].shaped
            var c = shaped.clusters[ci]
            if c.is_ligature_cont():
                continue
            var atom_end = ci + 1
            while (
                atom_end < self.run_end
                and shaped.clusters[atom_end].is_ligature_cont()
            ):
                atom_end += 1
            var j_extra = (
                self.j_amt if self.j_amt != 0.0
                and c.is_space_or_nbsp()
                and UInt32(atom_end) <= self.j_end else 0.0
            )
            if c.is_inline_glyph():
                return Optional[Glyph](
                    Glyph(
                        c.glyph_data,
                        0.0,
                        0.0,
                        shaped.atom_raw_advance(ci, atom_end) + j_extra,
                    )
                )
            var glyph_start = Int(c.glyph_data)
            var glyph_count = shaped.cluster_glyph_len(ci)
            if glyph_count > 0:
                self.sub_start = glyph_start
                self.sub_end = glyph_start + glyph_count
                self.sub_j_extra = j_extra


struct PositionedRunGlyphs(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var is_rtl: Bool
    var start: Int
    var end: Int
    var run_end: Int
    var cursor: Int
    var x: Float32
    var baseline: Float32
    var j_amt: Float32
    var j_end: UInt32
    var sub_start: Int
    var sub_end: Int
    var sub_gx: Float32
    var sub_j_extra: Float32
    var sub_update_x: Bool

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        is_rtl: Bool,
        start: Int,
        end: Int,
        run_end: Int,
        cursor: Int,
        x: Float32,
        baseline: Float32,
        j_amt: Float32,
        j_end: UInt32,
        sub_start: Int,
        sub_end: Int,
        sub_gx: Float32,
        sub_j_extra: Float32,
        sub_update_x: Bool,
    ):
        self.broken = broken
        self.is_rtl = is_rtl
        self.start = start
        self.end = end
        self.run_end = run_end
        self.cursor = cursor
        self.x = x
        self.baseline = baseline
        self.j_amt = j_amt
        self.j_end = j_end
        self.sub_start = sub_start
        self.sub_end = sub_end
        self.sub_gx = sub_gx
        self.sub_j_extra = sub_j_extra
        self.sub_update_x = sub_update_x

    def next_with_pen(mut self) -> Optional[Tuple[Float32, Glyph]]:
        ref shaped = self.broken[].shaped
        if (
            self.sub_start >= self.sub_end
            and not self.is_rtl
            and self.j_amt == 0.0
        ):
            var ci = self.cursor
            if ci >= self.end:
                return None
            var c = shaped.clusters[ci]
            var next = ci + 1
            if (
                c.is_inline_glyph()
                and not c.is_ligature_cont()
                and (
                    next >= self.run_end
                    or not shaped.clusters[next].is_ligature_cont()
                )
            ):
                var g = Glyph(c.glyph_data, 0.0, 0.0, c.advance)
                var gx = self.x
                self.cursor = next
                self.x += c.advance
                return Optional[Tuple[Float32, Glyph]]((gx, g))
        return self._next_with_pen_slow()

    def _next_with_pen_slow(mut self) -> Optional[Tuple[Float32, Glyph]]:
        while True:
            ref shaped = self.broken[].shaped
            if self.sub_start < self.sub_end:
                var g = shaped.glyphs[self.sub_start]
                self.sub_start += 1
                var extra = (
                    self.sub_j_extra if self.sub_start == self.sub_end else 0.0
                )
                var gx = self.sub_gx
                g.advance += extra
                self.sub_gx += g.advance
                if self.sub_update_x:
                    self.x = self.sub_gx
                return Optional[Tuple[Float32, Glyph]]((gx, g))
            if not self.is_rtl:
                if self.cursor >= self.end:
                    return None
                var ci = self.cursor
                var c = shaped.clusters[ci]
                if c.is_ligature_cont():
                    self.x += c.advance
                    self.cursor += 1
                    continue
                var full_end = ci + 1
                while (
                    full_end < self.run_end
                    and shaped.clusters[full_end].is_ligature_cont()
                ):
                    full_end += 1
                var j_extra = (
                    self.j_amt if self.j_amt != 0.0
                    and c.is_space_or_nbsp()
                    and UInt32(full_end) <= self.j_end else 0.0
                )
                var full_adv = shaped.atom_raw_advance(ci, full_end) + j_extra
                var gx = self.x
                var complete = full_end <= self.end
                if complete:
                    self.cursor = full_end
                else:
                    for i in range(ci, self.end):
                        self.x += shaped.clusters[i].advance
                    self.x += j_extra
                    self.cursor = self.end
                if c.is_inline_glyph():
                    if complete:
                        self.x += full_adv
                    return Optional[Tuple[Float32, Glyph]](
                        (gx, Glyph(c.glyph_data, 0.0, 0.0, full_adv))
                    )
                var glyph_start = Int(c.glyph_data)
                var glyph_count = shaped.cluster_glyph_len(ci)
                if glyph_count > 0:
                    self.sub_start = glyph_start
                    self.sub_end = glyph_start + glyph_count
                    self.sub_gx = gx
                    self.sub_j_extra = j_extra
                    self.sub_update_x = complete
                elif complete:
                    self.x += full_adv
            else:
                if self.cursor <= self.start:
                    return None
                var ci = self.cursor - 1
                while (
                    ci > self.start and shaped.clusters[ci].is_ligature_cont()
                ):
                    ci -= 1
                var c = shaped.clusters[ci]
                if c.is_ligature_cont():
                    for i in range(self.start, self.cursor):
                        self.x += shaped.clusters[i].advance
                    self.cursor = self.start
                    return None
                var full_end = ci + 1
                while (
                    full_end < self.run_end
                    and shaped.clusters[full_end].is_ligature_cont()
                ):
                    full_end += 1
                var j_extra = (
                    self.j_amt if self.j_amt != 0.0
                    and c.is_space_or_nbsp()
                    and UInt32(full_end) <= self.j_end else 0.0
                )
                var full_adv = shaped.atom_raw_advance(ci, full_end) + j_extra
                var complete = full_end <= self.end
                var gx = self.x
                if not complete:
                    var outside_left = Float32(0.0)
                    for i in range(self.end, full_end):
                        outside_left += shaped.clusters[i].advance
                    var inside = Float32(0.0)
                    for i in range(ci, self.end):
                        inside += shaped.clusters[i].advance
                    gx = self.x - outside_left
                    self.x += inside + j_extra
                self.cursor = ci
                if c.is_inline_glyph():
                    if complete:
                        self.x += full_adv
                    return Optional[Tuple[Float32, Glyph]](
                        (gx, Glyph(c.glyph_data, 0.0, 0.0, full_adv))
                    )
                var glyph_start = Int(c.glyph_data)
                var glyph_count = shaped.cluster_glyph_len(ci)
                if glyph_count > 0:
                    self.sub_start = glyph_start
                    self.sub_end = glyph_start + glyph_count
                    self.sub_gx = gx
                    self.sub_j_extra = j_extra
                    self.sub_update_x = complete
                elif complete:
                    self.x += full_adv

    def next(mut self) -> Optional[Glyph]:
        var item = self.next_with_pen()
        if not item:
            return None
        var pair = item.value()
        var g = pair[1]
        g.x += pair[0]
        g.y += self.baseline
        return Optional[Glyph](g)


struct ClusterGlyphs(Copyable, ImplicitlyCopyable, Movable):
    var broken: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var has_inline: Bool
    var inline_cluster: ShapedCluster
    var start: Int
    var end: Int
    var j_extra: Float32

    def __init__(
        out self,
        broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
        has_inline: Bool,
        inline_cluster: ShapedCluster,
        start: Int,
        end: Int,
        j_extra: Float32,
    ):
        self.broken = broken
        self.has_inline = has_inline
        self.inline_cluster = inline_cluster
        self.start = start
        self.end = end
        self.j_extra = j_extra

    def next(mut self) -> Optional[Glyph]:
        if self.has_inline:
            self.has_inline = False
            return Optional[Glyph](
                Glyph(self.inline_cluster.glyph_data, 0.0, 0.0, self.j_extra)
            )
        if self.start >= self.end:
            return None
        var g = self.broken[].shaped.glyphs[self.start]
        self.start += 1
        if self.start == self.end:
            g.advance += self.j_extra
        return Optional[Glyph](g)


def justify_shift_before_pos(
    broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
    line_index: Int,
    rel_pos: Int,
) -> Float32:
    var ex = LineView(broken, line_index).extra()
    if not ex or ex.value().justify_per_gap == 0.0 or rel_pos == 0:
        return 0.0
    var extra = ex.value()
    var bounds = broken[].line_item_range(line_index)
    var total_clusters = len(broken[].shaped.clusters)
    var shift = Float32(0.0)
    for abs_idx in range(bounds[0], bounds[0] + rel_pos):
        var item = broken[].items[abs_idx]
        if item.is_inline_box():
            continue
        var sl = broken[].glyph_slices[Int(item.index)]
        var ci = Int(sl.cluster_start)
        var sl_end = Int(sl.cluster_end)
        while ci < sl_end:
            if broken[].shaped.clusters[ci].is_ligature_cont():
                ci += 1
                continue
            var atom_end = ci + 1
            while (
                atom_end < total_clusters
                and broken[].shaped.clusters[atom_end].is_ligature_cont()
            ):
                atom_end += 1
            if (
                broken[].shaped.clusters[ci].is_space_or_nbsp()
                and UInt32(atom_end) <= extra.justify_end_cluster
            ):
                shift += extra.justify_per_gap
            ci = min(atom_end, sl_end)
    return shift


def justify_shift_at_byte(
    broken: Pointer[BrokenParagraph, MutUntrackedOrigin],
    line_index: Int,
    byte: Int,
) -> Float32:
    var ex = LineView(broken, line_index).extra()
    if not ex or ex.value().justify_per_gap == 0.0:
        return 0.0
    var extra = ex.value()
    var bounds = broken[].line_item_range(line_index)
    ref shaped = broken[].shaped
    var total_clusters = len(shaped.clusters)
    var shift = Float32(0.0)
    var found = Optional[Float32]()
    var best_end = -1
    var best_shift = Float32(0.0)
    for abs_idx in range(bounds[0], bounds[1]):
        var item = broken[].items[abs_idx]
        if item.is_inline_box():
            var ib = shaped.inline_boxes[Int(item.index)].inline_box
            if not ib.is_transparent_overlay() and ib.index == byte:
                return shift
            continue
        var sl = broken[].glyph_slices[Int(item.index)]
        var sl_start = Int(sl.cluster_start)
        var sl_end = Int(sl.cluster_end)
        if sl_start >= sl_end:
            continue
        var rtl = item.bidi_level().is_rtl()
        var item_total = Float32(0.0)
        var before_in_item = Float32(0.0)
        var hit_in_item = False
        var ci = sl_start
        while ci < sl_end:
            if shaped.clusters[ci].is_ligature_cont():
                ci += 1
                continue
            var atom_end = ci + 1
            while (
                atom_end < total_clusters
                and shaped.clusters[atom_end].is_ligature_cont()
            ):
                atom_end += 1
            var atom_start_b = Int(shaped.cluster_byte_range(ci)[0])
            var atom_end_b = Int(
                shaped.cluster_byte_range(min(atom_end, sl_end) - 1)[1]
            )
            var is_gap = (
                shaped.clusters[ci].is_space_or_nbsp()
                and UInt32(atom_end) <= extra.justify_end_cluster
            )
            if byte >= atom_start_b and byte < atom_end_b:
                hit_in_item = True
                if not rtl:
                    before_in_item = item_total
            if is_gap:
                item_total += extra.justify_per_gap
                if rtl and atom_start_b >= byte:
                    before_in_item += extra.justify_per_gap
            ci = min(atom_end, sl_end)
        if hit_in_item:
            found = Optional[Float32](shift + before_in_item)
            break
        var last_end = Int(shaped.cluster_byte_range(sl_end - 1)[1])
        if last_end <= byte and last_end >= best_end:
            best_end = last_end
            best_shift = shift if rtl else shift + item_total
        shift += item_total
    if found:
        return found.value()
    return best_shift if best_end >= 0 else 0.0
