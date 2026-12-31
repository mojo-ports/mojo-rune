# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/symbol_spacing.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ink collision spacing for symbols and vertically stacked combining marks."""

from std.collections import List, Optional
from std.math import isfinite
from rune_font.be import Rect, Tag
from rune_font.bitmap_strike_select import (
    BITMAP_FMT_CBDT,
    BITMAP_FMT_SBIX,
    DATA_BGRA,
    DATA_PNG,
    ORIGIN_BOTTOM_LEFT,
    select_bitmap_glyph,
)
from rune_font.cff import CffScratch
from rune_font.color.traverse import colr_glyph_bounds
from rune_font.glyf import GlyphScratch
from rune_font.outline import OutlineSink
from rune_font.outline_glyph import outline_glyph_scaled
from rune_font.sfnt import FontRef
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import Glyph
from rune_text.engine.unicode import Whitespace
from rune_text.engine.views.mod import (
    ClusterView,
    GlyphRunView,
    PositionedItem,
    RunView,
    lines,
)
from rune_text_fonts.fallback import is_collision_guarded_symbol
from rune_text_types.tt_span import is_hidden_size
from rune_unicode.utf8 import cp_at, is_boundary

comptime MIN_SYMBOL_GAP_EM: Float32 = 0.08
comptime MIN_MARK_GAP_EM: Float32 = 0.06
comptime OVERLAP_EPS_PX: Float32 = 0.25
comptime ABOVE_MARK_MIN_EM: Float32 = 0.48
comptime BELOW_MARK_MAX_EM: Float32 = 0.02
comptime TAG_COLR: Tag = Tag(0x434F4C52)
comptime TAG_SBIX: Tag = Tag(0x73626978)
comptime TAG_CBDT: Tag = Tag(0x43424454)


struct BoundsPen(Copyable, OutlineSink):
    var x_min: Float32
    var y_min: Float32
    var x_max: Float32
    var y_max: Float32
    var any: Bool

    def __init__(out self):
        self.x_min = Float32(1.0e30)
        self.y_min = Float32(1.0e30)
        self.x_max = Float32(-1.0e30)
        self.y_max = Float32(-1.0e30)
        self.any = False

    def add(mut self, x: Float32, y: Float32):
        self.x_min = min(self.x_min, x)
        self.y_min = min(self.y_min, y)
        self.x_max = max(self.x_max, x)
        self.y_max = max(self.y_max, y)
        self.any = True

    def move_to(mut self, x: Float32, y: Float32):
        self.add(x, y)

    def line_to(mut self, x: Float32, y: Float32):
        self.add(x, y)

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.add(cx, cy)
        self.add(x, y)

    def curve_to(
        mut self,
        c1x: Float32,
        c1y: Float32,
        c2x: Float32,
        c2y: Float32,
        x: Float32,
        y: Float32,
    ):
        self.add(c1x, c1y)
        self.add(c2x, c2y)
        self.add(x, y)

    def close(mut self):
        pass


def _glyph_bounds(
    font: FontRef,
    gid: UInt32,
    size: Float32,
    coords: List[Int16],
    mut scratch: GlyphScratch,
    mut cff_scratch: CffScratch,
) -> Optional[Tuple[Float32, Float32, Float32, Float32]]:
    if gid > 0xFFFF or not isfinite(size) or size <= 0.0:
        return None
    var upem: Float32
    try:
        upem = Float32(font.head().units_per_em)
    except:
        return None
    if upem <= 0.0:
        return None
    var pen = BoundsPen()
    try:
        _ = outline_glyph_scaled(
            font, UInt16(gid), coords, size / upem, scratch, cff_scratch, pen
        )
    except:
        return None
    if not pen.any:
        return None
    return Optional[Tuple[Float32, Float32, Float32, Float32]](
        (pen.x_min, pen.y_min, pen.x_max, pen.y_max)
    )


def _bitmap_x_bounds(
    font: FontRef, gid: UInt16, size: Float32
) -> Optional[Tuple[Float32, Float32]]:
    if not isfinite(size) or size <= 0.0:
        return None
    var selected = select_bitmap_glyph(font, BITMAP_FMT_SBIX, True, size, gid)
    if not selected:
        selected = select_bitmap_glyph(font, BITMAP_FMT_CBDT, True, size, gid)
    if not selected:
        return None
    var bitmap = selected.value().copy()
    if bitmap.ppem_x <= 0.0:
        return None
    var src_w: UInt32
    if bitmap.kind == DATA_PNG:
        var data = bitmap.data.copy()
        if len(data) < 24:
            return None
        if (
            data[0] != 0x89
            or data[1] != 0x50
            or data[2] != 0x4E
            or data[3] != 0x47
            or data[4] != 0x0D
            or data[5] != 0x0A
            or data[6] != 0x1A
            or data[7] != 0x0A
        ):
            return None
        src_w = (
            (UInt32(data[16]) << 24)
            | (UInt32(data[17]) << 16)
            | (UInt32(data[18]) << 8)
            | UInt32(data[19])
        )
    elif bitmap.kind == DATA_BGRA:
        src_w = bitmap.width
    else:
        return None
    if src_w == 0:
        return None
    var scale_x = size / bitmap.ppem_x
    var left = bitmap.inner_bearing_x * scale_x
    if bitmap.placement_origin == ORIGIN_BOTTOM_LEFT:
        var upem: Float32 = 0.0
        try:
            upem = Float32(font.head().units_per_em)
        except:
            pass
        var outer_x: Float32 = 0.0
        if upem > 0.0:
            outer_x = bitmap.bearing_x * bitmap.ppem_x / upem
        left = (outer_x + bitmap.inner_bearing_x) * scale_x
    return Optional[Tuple[Float32, Float32]](
        (left, left + Float32(src_w) * scale_x)
    )


def _glyph_x_bounds(
    font: FontRef,
    gid: UInt32,
    size: Float32,
    coords: List[Int16],
    has_colr: Bool,
    has_bitmap: Bool,
    mut scratch: GlyphScratch,
    mut cff_scratch: CffScratch,
) -> Optional[Tuple[Float32, Float32]]:
    if gid > 0xFFFF:
        return None
    var gid16 = UInt16(gid)
    if has_colr:
        var bounds = colr_glyph_bounds(
            font, gid16, Optional[Float32](size), coords
        )
        if bounds:
            var rect = bounds.value()
            return Optional[Tuple[Float32, Float32]]((rect.x_min, rect.x_max))
    if has_bitmap:
        var bitmap_bounds = _bitmap_x_bounds(font, gid16, size)
        if bitmap_bounds:
            return bitmap_bounds
    var bounds = _glyph_bounds(font, gid, size, coords, scratch, cff_scratch)
    if bounds:
        var rect = bounds.value()
        return Optional[Tuple[Float32, Float32]]((rect[0], rect[2]))
    return None


def _ascii_ws_byte(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13


def _is_ascii(text: String) -> Bool:
    for b in text.as_bytes():
        if b >= 0x80:
            return False
    return True


def guarded_symbol_span(text: String) -> Optional[Tuple[Int, Int]]:
    """Returns the byte extent of non-isolated collision guarded symbols, if any.
    """
    var bytes = text.as_bytes()
    var start = len(bytes)
    var end = 0
    var i = 0
    while i < len(bytes):
        if bytes[i] != 0xE2 or i + 2 >= len(bytes):
            i += 1
            continue
        var cp = cp_at(bytes, i)
        if not is_collision_guarded_symbol(cp):
            i += 1
            continue
        var char_end = i + 3
        var left_ws = i == 0 or _ascii_ws_byte(bytes[i - 1])
        var right_ws = char_end == len(bytes) or (
            _ascii_ws_byte(bytes[char_end])
            and (char_end + 1 >= len(bytes) or bytes[char_end + 1] < 0x80)
        )
        if cp == 0x20E3 or not (left_ws and right_ws):
            start = min(start, i)
            end = max(end, char_end)
        i = char_end
    if start < end:
        return Optional[Tuple[Int, Int]]((start, end))
    return None


def _has_whitespace_between(
    text: String, a: Tuple[Int, Int], b: Tuple[Int, Int]
) -> Bool:
    var lo = -1
    var hi = -1
    if a[1] <= b[0]:
        lo = a[1]
        hi = b[0]
    elif b[1] <= a[0]:
        lo = b[1]
        hi = a[0]
    if lo < 0:
        return False
    var between = String(text[byte=lo:hi])
    for cp in between.codepoints():
        if Whitespace.from_char(UInt32(cp.to_u32())).is_whitespace():
            return True
    return False


struct LazyRunFont(Movable):
    var state: Int
    var font: Optional[FontRef]
    var coords: List[Int16]
    var scratch: GlyphScratch
    var cff_scratch: CffScratch
    var has_colr: Bool
    var has_bitmap: Bool

    def __init__(out self):
        self.state = 0
        self.font = None
        self.coords = List[Int16]()
        self.scratch = GlyphScratch()
        self.cff_scratch = CffScratch()
        self.has_colr = False
        self.has_bitmap = False


@fieldwise_init
struct RawCluster(Copyable):
    var cluster: ClusterView
    var run_index: Int
    var pen_x: Float32
    var font_size: Float32
    var range_start: Int
    var range_end: Int
    var guarded: Bool


def _resolve_cluster_ink(
    raw: RawCluster,
    runs: List[RunView],
    mut fonts: List[LazyRunFont],
) -> Optional[Tuple[Float32, Float32]]:
    ref entry = fonts[raw.run_index]
    if entry.state == 0:
        var run = runs[raw.run_index]
        var face_ptr = run.font()
        ref face = face_ptr[]
        try:
            entry.font = Optional[FontRef](
                FontRef(face.blob.data.copy(), face.index)
            )
            entry.coords = run.normalized_coords()
            var font = entry.font.value().copy()
            entry.has_colr = font.has_table(TAG_COLR)
            entry.has_bitmap = font.has_table(TAG_SBIX) or font.has_table(
                TAG_CBDT
            )
            entry.state = 2
        except:
            entry.state = 1
    if entry.state != 2 or not entry.font:
        return None
    var font = entry.font.value().copy()
    var ink_left = Float32(1.0e30)
    var ink_right = Float32(-1.0e30)
    var gx = raw.pen_x
    var glyphs = raw.cluster.glyphs()
    while True:
        var maybe_glyph = glyphs.next()
        if not maybe_glyph:
            break
        var glyph = maybe_glyph.value()
        var bounds = _glyph_x_bounds(
            font,
            glyph.id,
            raw.font_size,
            entry.coords,
            entry.has_colr,
            entry.has_bitmap,
            entry.scratch,
            entry.cff_scratch,
        )
        if bounds:
            ink_left = min(ink_left, gx + glyph.x + bounds.value()[0])
            ink_right = max(ink_right, gx + glyph.x + bounds.value()[1])
        gx += glyph.advance
    if ink_left < ink_right:
        return Optional[Tuple[Float32, Float32]]((ink_left, ink_right))
    return None


trait BaseSpacing:
    def base_at(self, byte_index: Int) -> Float32:
        ...


def _check_pair_overlap[
    B: BaseSpacing
](
    text: String,
    scale: Float32,
    a: RawCluster,
    a_ink: Tuple[Float32, Float32],
    b: RawCluster,
    b_ink: Tuple[Float32, Float32],
    exact: List[Tuple[Int, Int, Float32]],
    mut extras: List[Tuple[Int, Int, Float32]],
    base_at: B,
):
    if (
        a.range_start >= a.range_end
        or (a.range_start == b.range_start and a.range_end == b.range_end)
        or not is_boundary(text.as_bytes(), a.range_start)
        or not is_boundary(text.as_bytes(), a.range_end)
        or _has_whitespace_between(
            text,
            (a.range_start, a.range_end),
            (b.range_start, b.range_end),
        )
    ):
        return
    var min_gap = max(MIN_SYMBOL_GAP_EM * min(a.font_size, b.font_size), 1.0)
    var overlap = (a_ink[1] + min_gap) - b_ink[0]
    if overlap <= OVERLAP_EPS_PX:
        return
    var current = base_at.base_at(a.range_start)
    for i in range(len(exact) - 1, -1, -1):
        if exact[i][0] <= a.range_start and a.range_start < exact[i][1]:
            current = exact[i][2]
            break
    extras.append((a.range_start, a.range_end, current + overlap / scale))


def merge_symbol_spacing[
    B: BaseSpacing
](
    mut layout: BrokenParagraph,
    text: String,
    scale: Float32,
    mut exact: List[Tuple[Int, Int, Float32]],
    base_at: B,
):
    """Appends collision spacing adjustments for adjacent standalone symbols."""
    if _is_ascii(text) or not isfinite(scale) or scale <= 0.0:
        return
    var guarded_span = guarded_symbol_span(text)
    if not guarded_span:
        return
    var span = guarded_span.value()
    var extras = List[Tuple[Int, Int, Float32]]()
    var line_views = lines(layout)
    while True:
        var maybe_line = line_views.next()
        if not maybe_line:
            break
        var line = maybe_line.value()
        var lr = line.text_range()
        if lr[0] >= lr[1] or lr[1] <= span[0] or lr[0] >= span[1]:
            continue
        var runs = List[RunView]()
        var raw = List[RawCluster]()
        var any_guarded = False
        var line_has_rtl = False
        var items = line.items()
        while True:
            var maybe_item = items.next()
            if not maybe_item:
                break
            var item = maybe_item.value()
            match item:
                case PositionedItem.GlyphRun(glyph_run):
                    var run = glyph_run.run()
                    var font_size = run.font_size()
                    if is_hidden_size(font_size) or font_size <= 0.0:
                        continue
                    line_has_rtl = line_has_rtl or run.is_rtl()
                    var run_index = len(runs)
                    runs.append(run)
                    var pen_x = glyph_run.offset()
                    var clusters = glyph_run.visual_clusters()
                    while True:
                        var maybe_cluster = clusters.next()
                        if not maybe_cluster:
                            break
                        var cluster = maybe_cluster.value()
                        var range = cluster.text_range()
                        var slice = String(text[byte = range[0] : range[1]])
                        var is_ws = slice.byte_length() == 0
                        if not is_ws:
                            is_ws = True
                            for cp in slice.codepoints():
                                if not Whitespace.from_char(
                                    UInt32(cp.to_u32())
                                ).is_whitespace():
                                    is_ws = False
                                    break
                        if not is_ws:
                            var guarded = False
                            for cp in slice.codepoints():
                                if is_collision_guarded_symbol(
                                    UInt32(cp.to_u32())
                                ):
                                    guarded = True
                                    break
                            any_guarded = any_guarded or guarded
                            raw.append(
                                RawCluster(
                                    cluster,
                                    run_index,
                                    pen_x,
                                    font_size,
                                    range[0],
                                    range[1],
                                    guarded,
                                )
                            )
                        pen_x += cluster.advance()
                case _:
                    pass
        if not any_guarded or len(raw) < 2:
            continue
        var fonts = List[LazyRunFont]()
        for _ in range(len(runs)):
            fonts.append(LazyRunFont())
        for g in range(len(raw)):
            if not raw[g].guarded:
                continue
            var g_ink = _resolve_cluster_ink(raw[g], runs, fonts)
            if not g_ink:
                continue
            for i in range(g - 1, -1, -1):
                if (
                    not line_has_rtl
                    and raw[i].range_end <= raw[g].range_start
                    and _has_whitespace_between(
                        text,
                        (raw[i].range_start, raw[i].range_end),
                        (raw[g].range_start, raw[g].range_end),
                    )
                ):
                    break
                var a_ink = _resolve_cluster_ink(raw[i], runs, fonts)
                if not a_ink:
                    continue
                if not raw[i].guarded:
                    _check_pair_overlap(
                        text,
                        scale,
                        raw[i],
                        a_ink.value(),
                        raw[g],
                        g_ink.value(),
                        exact,
                        extras,
                        base_at,
                    )
                break
            for j in range(g + 1, len(raw)):
                if (
                    not line_has_rtl
                    and raw[g].range_end <= raw[j].range_start
                    and _has_whitespace_between(
                        text,
                        (raw[g].range_start, raw[g].range_end),
                        (raw[j].range_start, raw[j].range_end),
                    )
                ):
                    break
                var b_ink = _resolve_cluster_ink(raw[j], runs, fonts)
                if not b_ink:
                    continue
                _check_pair_overlap(
                    text,
                    scale,
                    raw[g],
                    g_ink.value(),
                    raw[j],
                    b_ink.value(),
                    exact,
                    extras,
                    base_at,
                )
                break
    for extra in extras:
        exact.append(extra)


def _marks_precede_base(run: RunView) -> Bool:
    var clusters = run.visual_clusters()
    while True:
        var maybe_cluster = clusters.next()
        if not maybe_cluster:
            return False
        var glyphs = maybe_cluster.value().glyphs()
        var saw_zero = False
        while True:
            var maybe_glyph = glyphs.next()
            if not maybe_glyph:
                break
            var glyph = maybe_glyph.value()
            if glyph.advance == 0.0:
                saw_zero = True
            elif saw_zero:
                return True
            else:
                break


struct MarkFont(Movable):
    var state: Int
    var font: Optional[FontRef]
    var coords: List[Int16]
    var scratch: GlyphScratch
    var cff_scratch: CffScratch

    def __init__(out self):
        self.state = 0
        self.font = None
        self.coords = List[Int16]()
        self.scratch = GlyphScratch()
        self.cff_scratch = CffScratch()


def _resolve_mark_y(
    mut font: MarkFont,
    font_size: Float32,
    glyph: Glyph,
    base: Tuple[UInt32, Float32],
    mut env: Optional[Tuple[Float32, Float32]],
    mut env_ready: Bool,
) -> Optional[Tuple[Float32, Bool]]:
    if font.state != 2 or not font.font:
        return None
    var bounds = _glyph_bounds(
        font.font.value(),
        glyph.id,
        font_size,
        font.coords,
        font.scratch,
        font.cff_scratch,
    )
    if not bounds:
        return None
    var y_min = bounds.value()[1]
    var y_max = bounds.value()[3]
    var y = glyph.y
    var m_top = y - y_max
    var m_bot = y - y_min
    var above_thresh = ABOVE_MARK_MIN_EM * font_size
    var below_thresh = BELOW_MARK_MAX_EM * font_size
    var is_above = m_bot <= -above_thresh
    var is_below = not is_above and m_top >= -below_thresh
    if not is_above and not is_below:
        return Optional[Tuple[Float32, Bool]]((y, False))
    if not env_ready:
        var base_bounds = _glyph_bounds(
            font.font.value(),
            base[0],
            font_size,
            font.coords,
            font.scratch,
            font.cff_scratch,
        )
        if base_bounds:
            env = Optional[Tuple[Float32, Float32]](
                (
                    base[1] - base_bounds.value()[3],
                    base[1] - base_bounds.value()[1],
                )
            )
        else:
            env = None
        env_ready = True
    if not env:
        return Optional[Tuple[Float32, Bool]]((y, False))
    var envelope = env.value()
    var env_top = envelope[0]
    var env_bot = envelope[1]
    var min_gap = max(MIN_MARK_GAP_EM * font_size, 1.0)
    var adjusted = False
    if is_above:
        if (
            m_bot + min_gap > env_top
            and m_top < env_bot
            and env_top < -above_thresh
        ):
            y += (env_top - min_gap) - m_bot
            adjusted = True
        env = Optional[Tuple[Float32, Float32]](
            (min(env_top, y - y_max), env_bot)
        )
    else:
        if (
            m_top - min_gap < env_bot
            and m_bot > env_top
            and env_bot > -below_thresh
        ):
            y += (env_bot + min_gap) - m_top
            adjusted = True
        env = Optional[Tuple[Float32, Float32]](
            (env_top, max(env_bot, y - y_min))
        )
    return Optional[Tuple[Float32, Bool]]((y, adjusted))


def _load_mark_font(run: RunView) -> MarkFont:
    var out = MarkFont()
    var face_ptr = run.font()
    ref face = face_ptr[]
    try:
        out.font = Optional[FontRef](FontRef(face.blob.data.copy(), face.index))
        out.coords = run.normalized_coords()
        out.state = 2
    except:
        out.state = 1
    return out^


struct RunMarkY(Movable):
    var rtl_values: List[Float32]
    var rtl_index: Int
    var active: Bool
    var font_size: Float32
    var has_base: Bool
    var last_base: Tuple[UInt32, Float32]
    var env: Optional[Tuple[Float32, Float32]]
    var env_ready: Bool
    var has_empty_gid: Bool
    var last_empty_gid: UInt32
    var font: MarkFont

    def __init__(out self):
        self.rtl_values = List[Float32]()
        self.rtl_index = 0
        self.active = False
        self.font_size = 0.0
        self.has_base = False
        self.last_base = (0, 0.0)
        self.env = None
        self.env_ready = False
        self.has_empty_gid = False
        self.last_empty_gid = 0
        self.font = MarkFont()

    @staticmethod
    def new(glyph_run: GlyphRunView) -> RunMarkY:
        var out = RunMarkY()
        var run = glyph_run.run()
        var font_size = run.font_size()
        if is_hidden_size(font_size) or font_size <= 0.0:
            return out^
        if run.is_rtl():
            var ys = run_mark_y_offsets(glyph_run)
            if ys:
                out.rtl_values = ys.take()
            return out^
        out.active = True
        out.font_size = font_size
        return out^

    def next_y(mut self, glyph_run: GlyphRunView, glyph: Glyph) -> Float32:
        if not self.active:
            if self.rtl_index < len(self.rtl_values):
                var y = self.rtl_values[self.rtl_index]
                self.rtl_index += 1
                return y
            return glyph.y
        if glyph.advance != 0.0:
            self.last_base = (glyph.id, glyph.y)
            self.has_base = True
            self.env_ready = False
            return glyph.y
        return self._next_y_slow(glyph_run, glyph)

    def skip(mut self, glyph_run: GlyphRunView, glyph: Glyph):
        if not self.active:
            if self.rtl_index < len(self.rtl_values):
                self.rtl_index += 1
            return
        if glyph.advance != 0.0:
            self.last_base = (glyph.id, glyph.y)
            self.has_base = True
            self.env_ready = False
            return
        _ = self._next_y_slow(glyph_run, glyph)

    def _next_y_slow(
        mut self, glyph_run: GlyphRunView, glyph: Glyph
    ) -> Float32:
        if not self.has_base or (
            self.has_empty_gid and self.last_empty_gid == glyph.id
        ):
            return glyph.y
        if self.font.state == 0:
            self.font = _load_mark_font(glyph_run.run())
        var resolved = _resolve_mark_y(
            self.font,
            self.font_size,
            glyph,
            self.last_base,
            self.env,
            self.env_ready,
        )
        if resolved:
            return resolved.value()[0]
        self.has_empty_gid = True
        self.last_empty_gid = glyph.id
        return glyph.y


def run_mark_y_offsets(glyph_run: GlyphRunView) -> Optional[List[Float32]]:
    """Computes stacked mark offsets in visual glyph order, or `None` when unchanged.
    """
    var run = glyph_run.run()
    var font_size = run.font_size()
    if is_hidden_size(font_size) or font_size <= 0.0:
        return None
    var glyphs = List[Glyph]()
    var has_zero_adv = False
    var iter = glyph_run.glyphs()
    while True:
        var maybe_glyph = iter.next()
        if not maybe_glyph:
            break
        var glyph = maybe_glyph.value()
        glyphs.append(glyph)
        if glyph.advance == 0.0:
            has_zero_adv = True
    if not has_zero_adv or len(glyphs) < 2:
        return None
    var reverse = run.is_rtl() and _marks_precede_base(run)
    var font = MarkFont()
    var last_base = (UInt32(0), Float32(0.0))
    var has_base = False
    var env = Optional[Tuple[Float32, Float32]]()
    var env_ready = False
    var has_empty_gid = False
    var last_empty_gid = UInt32(0)
    var ys = List[Float32]()
    for i in range(len(glyphs)):
        ys.append(glyphs[i].y)
    var adjusted_any = False
    for step in range(len(glyphs)):
        var idx = len(glyphs) - 1 - step if reverse else step
        var glyph = glyphs[idx]
        if glyph.advance != 0.0:
            last_base = (glyph.id, glyph.y)
            has_base = True
            env_ready = False
            continue
        if not has_base or (has_empty_gid and last_empty_gid == glyph.id):
            continue
        if font.state == 0:
            font = _load_mark_font(run)
        var resolved = _resolve_mark_y(
            font, font_size, glyph, last_base, env, env_ready
        )
        if not resolved:
            has_empty_gid = True
            last_empty_gid = glyph.id
            continue
        if resolved.value()[1]:
            ys[idx] = resolved.value()[0]
            adjusted_any = True
    if adjusted_any:
        return Optional[List[Float32]](ys^)
    return None
