# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/traverse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""COLR traversal: walks a v1 paint graph (or v0 layer stack) and drives a painter in y-up font
units, plus glyph bounds.

Deviations from upstream:
- Painter: `ColorRecorder` (painter.mojo) replaces the `ColorPainter` trait object. `colr_paint`
  records calls into it; `colr_glyph_bounds` records, then replays the recorded ops into the bounds
  computation. Bounds are a min/max union over points, so replay order gives the same result as
  upstream's interleaved `BoundsPainter`.
- Upstream `Colr::paint` etc. are free functions here (`colr_paint`, `colr_paint_glyph`,
  `colr_glyph_bounds`).
- `try_reserve` for the stop buffer is not modelled.
- `MAX_COLR_NODES` (16384) and the depth cap `MAX_COLR_DEPTH` (64) are unchanged.
- Errors: `CompositeDepthExceeded` maps to `ERR_COMPOSITE`, `InvalidGlyphId` to `ERR_GLYPH_ID`,
  `InvalidTable(COLR)` to `invalid_table(COLR_TAG)`, `Overflow` to `ERR_OVERFLOW`.
"""
from std.math import isfinite
from rune_font.be import ERR_COMPOSITE, ERR_GLYPH_ID, ERR_OVERFLOW, Rect, invalid_table
from rune_font.glyf import GlyphScratch
from rune_font.cff import CffScratch
from rune_font.outline import OutlineSink
from rune_font.outline_glyph import outline_glyph
from rune_font.sfnt import FontRef
from rune_font.color.brush import (
    Brush,
    BrushOutcome,
    ResolvedBrush,
    SolidBrush,
    resolve_brush,
    sin_cos_pi,
    tan_pi,
)
from rune_font.color.colr import MAX_COLR_DEPTH, Colr, colr_from_font
from rune_font.color.paint import (
    COLR_TAG,
    Affine2D,
    ClipBox,
    ColorStop,
    CompositeMode,
    Paint,
    PaintRef,
)
from rune_font.color.painter import ColorRecorder, PaintOp


comptime MAX_COLR_NODES: UInt32 = 16_384


@fieldwise_init
struct TransformRef(Copyable, ImplicitlyCopyable):
    """Affine transform plus the paint it applies to (Rust `paint_as_transform` result)."""
    var affine: Affine2D
    var paint: PaintRef


def is_brush_paint(paint: Paint) -> Bool:
    match paint:
        case Paint.Solid(_):
            return True
        case Paint.LinearGradient(_):
            return True
        case Paint.RadialGradient(_):
            return True
        case Paint.SweepGradient(_):
            return True
        case _:
            return False


def paint_as_transform(paint: Paint) -> Optional[TransformRef]:
    """Splits a transform-like node (Transform, Translate, Scale, Rotate, Skew) into its matrix and
    child; `None` for any other node."""
    match paint:
        case Paint.Transform(t):
            return TransformRef(t.affine, t.paint)
        case Paint.Translate(t):
            return TransformRef(Affine2D(1.0, 0.0, 0.0, 1.0, t.dx, t.dy), t.paint)
        case Paint.Scale(s):
            return TransformRef(
                Affine2D(s.sx, 0.0, 0.0, s.sy, s.cx - s.sx * s.cx, s.cy - s.sy * s.cy),
                s.paint,
            )
        case Paint.Rotate(r):
            var sc = sin_cos_pi(r.angle)
            var sin_v = sc[0]
            var cos_v = sc[1]
            return TransformRef(
                Affine2D(
                    cos_v,
                    sin_v,
                    -sin_v,
                    cos_v,
                    sin_v * r.cy + (1.0 - cos_v) * r.cx,
                    -sin_v * r.cx + (1.0 - cos_v) * r.cy,
                ),
                r.paint,
            )
        case Paint.Skew(k):
            var tan_x = tan_pi(k.x_skew)
            var tan_y = tan_pi(k.y_skew)
            return TransformRef(
                Affine2D(1.0, tan_y, -tan_x, 1.0, tan_x * k.cy, -tan_y * k.cx),
                k.paint,
            )
        case _:
            return None


struct VisitStack(Copyable):
    """Active paint references on the current path; detects cycles and caps the depth."""
    var refs: List[PaintRef]

    def __init__(out self):
        self.refs = List[PaintRef]()

    def depth(self) -> Int:
        return len(self.refs)

    def push(mut self, paint: PaintRef) raises:
        for i in range(len(self.refs)):
            if self.refs[i] == paint:
                raise Error(ERR_COMPOSITE)
        if len(self.refs) >= MAX_COLR_DEPTH:
            raise Error(ERR_COMPOSITE)
        self.refs.append(paint)

    def pop(mut self):
        if len(self.refs) > 0:
            _ = self.refs.pop()

    def truncate(mut self, n: Int):
        while len(self.refs) > n:
            _ = self.refs.pop()


struct Traverser(Copyable):
    var colr: Colr
    var coords: List[Int16]
    var stops: List[ColorStop]
    var stack: VisitStack
    var nodes_left: UInt32

    def __init__(out self, var colr: Colr, var coords: List[Int16]):
        self.colr = colr^
        self.coords = coords^
        self.stops = List[ColorStop]()
        self.stack = VisitStack()
        self.nodes_left = MAX_COLR_NODES

    def decode(mut self, paint_ref: PaintRef) raises -> Paint:
        if self.nodes_left == 0:
            raise Error(ERR_COMPOSITE)
        self.nodes_left -= 1
        return self.colr.v1_paint(paint_ref, self.coords)

    def enter_and_decode(mut self, paint_ref: PaintRef) raises -> Paint:
        self.stack.push(paint_ref)
        return self.decode(paint_ref)

    def enter_truncating(mut self, paint_ref: PaintRef, saved_len: Int) raises -> Paint:
        try:
            return self.enter_and_decode(paint_ref)
        except e:
            self.stack.truncate(saved_len)
            raise e^

    def resolve_truncating(mut self, paint: Paint, saved_len: Int) raises -> ResolvedBrush:
        try:
            return resolve_brush(paint, self.coords, self.stops)
        except e:
            self.stack.truncate(saved_len)
            raise e^

    def visit(mut self, paint_ref: PaintRef, mut rec: ColorRecorder) raises:
        self.stack.push(paint_ref)
        try:
            var p = self.decode(paint_ref)
            self.visit_decoded(p, rec)
        except e:
            self.stack.pop()
            raise e^
        self.stack.pop()

    def visit_decoded(mut self, paint: Paint, mut rec: ColorRecorder) raises:
        if is_brush_paint(paint):
            var rb = resolve_brush(paint, self.coords, self.stops)
            if rb.outcome == BrushOutcome.Some:
                rec.fill(rb.brush.value())
            return

        match paint:
            case Paint.ColrLayers(c):
                for i in range(Int(c.num_layers)):
                    if c.first_layer_index > UInt32(0xFFFF_FFFF) - UInt32(i):
                        raise Error(ERR_OVERFLOW)
                    var idx = c.first_layer_index + UInt32(i)
                    var layer_ref_opt = self.colr.v1_layer(idx)
                    if not layer_ref_opt:
                        raise invalid_table(COLR_TAG)
                    self.visit(layer_ref_opt.value(), rec)
            case Paint.Glyph(g):
                var saved_len = self.stack.depth()
                var brush_transform: Optional[Affine2D] = None
                var next_paint = self.enter_truncating(g.paint, saved_len)
                while True:
                    var tr = paint_as_transform(next_paint)
                    if not tr:
                        break
                    var transform = tr.value().affine
                    if brush_transform:
                        brush_transform = Optional[Affine2D](brush_transform.value().concat(transform))
                    else:
                        brush_transform = Optional[Affine2D](transform)
                    next_paint = self.enter_truncating(tr.value().paint, saved_len)
                var rb = self.resolve_truncating(next_paint, saved_len)
                if rb.outcome == BrushOutcome.Some:
                    rec.fill_glyph(g.glyph, brush_transform, rb.brush.value())
                    self.stack.truncate(saved_len)
                    return
                if rb.outcome == BrushOutcome.NonRendering:
                    self.stack.truncate(saved_len)
                    return
                rec.push_clip_glyph(g.glyph)
                if brush_transform:
                    rec.push_transform(brush_transform.value())
                try:
                    self.visit_decoded(next_paint, rec)
                except e:
                    if brush_transform:
                        rec.pop_transform()
                    rec.pop_clip()
                    self.stack.truncate(saved_len)
                    raise e^
                if brush_transform:
                    rec.pop_transform()
                rec.pop_clip()
                self.stack.truncate(saved_len)
            case Paint.ColrGlyph(c):
                var target_opt = self.colr.v1_paint_ref(c.glyph)
                if not target_opt:
                    raise Error(ERR_GLYPH_ID)
                var clip_box = self.colr.v1_clip_box(c.glyph, self.coords)
                if clip_box:
                    rec.push_clip_box(clip_box.value())
                try:
                    self.visit(target_opt.value(), rec)
                except e:
                    if clip_box:
                        rec.pop_clip()
                    raise e^
                if clip_box:
                    rec.pop_clip()
            case Paint.Composite(c):
                rec.push_layer(CompositeMode.SrcOver)
                try:
                    self.visit(c.backdrop, rec)
                except e:
                    rec.pop_layer()
                    raise e^
                rec.push_layer(c.mode)
                try:
                    self.visit(c.source, rec)
                except e:
                    rec.pop_layer()
                    rec.pop_layer()
                    raise e^
                rec.pop_layer()
                rec.pop_layer()
            case _:
                var tr_opt = paint_as_transform(paint)
                if not tr_opt:
                    raise invalid_table(COLR_TAG)
                var tr = tr_opt.value()
                rec.push_transform(tr.affine)
                try:
                    self.visit(tr.paint, rec)
                except e:
                    rec.pop_transform()
                    raise e^
                rec.pop_transform()


def colr_paint(
    colr: Colr, gid: UInt16, coords: List[Int16], mut rec: ColorRecorder
) raises -> Bool:
    """Traverses `gid` in `colr` (preferring v1 over v0) at normalized `coords`, recording the
    painter calls into `rec` in y-up font units. Returns `True` when a COLR entry was painted,
    `False` when `gid` has none. Errors on cycles, depth beyond `MAX_COLR_DEPTH` or node visits
    beyond `MAX_COLR_NODES`; the calls made before the error stay recorded (balanced)."""
    var root_opt = colr.v1_paint_ref(gid)
    if root_opt:
        var clip_box = colr.v1_clip_box(gid, coords)
        if clip_box:
            rec.push_clip_box(clip_box.value())
        var traverser = Traverser(colr.copy(), coords.copy())
        try:
            traverser.visit(root_opt.value(), rec)
        except e:
            if clip_box:
                rec.pop_clip()
            raise e^
        if clip_box:
            rec.pop_clip()
        return True
    var layers = colr.v0_layers(gid)
    if layers:
        for layer in layers.value():
            rec.fill_glyph(layer.glyph, None, Brush.Solid(SolidBrush(layer.palette_index, 1.0)))
        return True
    return False


def colr_paint_glyph(
    font: FontRef, gid: UInt16, coords: List[Int16], mut rec: ColorRecorder
) raises -> Bool:
    """Parses the font's `COLR` table and paints `gid` into `rec`. `False` when `font` has no
    `COLR` table or `gid` has no `COLR` entry."""
    var colr_opt = colr_from_font(font)
    if not colr_opt:
        return False
    return colr_paint(colr_opt.value(), gid, coords, rec)


def _include_point(mut bbox: Optional[Rect], x: Float32, y: Float32):
    if not isfinite(x) or not isfinite(y):
        return
    if bbox:
        var r = bbox.value()
        bbox = Optional[Rect](Rect(min(r.x_min, x), min(r.y_min, y), max(r.x_max, x), max(r.y_max, y)))
    else:
        bbox = Optional[Rect](Rect(x, y, x, y))


@fieldwise_init
struct BoundsPen(OutlineSink, Copyable):
    var transform: Affine2D
    var bounds: Optional[Rect]

    def add(mut self, x: Float32, y: Float32):
        var p = self.transform.apply(x, y)
        _include_point(self.bounds, p[0], p[1])

    def move_to(mut self, x: Float32, y: Float32):
        self.add(x, y)

    def line_to(mut self, x: Float32, y: Float32):
        self.add(x, y)

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.add(cx, cy)
        self.add(x, y)

    def curve_to(mut self, c1x: Float32, c1y: Float32, c2x: Float32, c2y: Float32, x: Float32, y: Float32):
        self.add(c1x, c1y)
        self.add(c2x, c2y)
        self.add(x, y)

    def close(mut self):
        pass


def _include_glyph(
    font: FontRef,
    gid: UInt16,
    coords: List[Int16],
    cur: Affine2D,
    mut scratch: GlyphScratch,
    mut cff_scratch: CffScratch,
    mut bounds: Optional[Rect],
):
    var pen = BoundsPen(cur, bounds)
    try:
        _ = outline_glyph(font, gid, coords, scratch, cff_scratch, pen)
    except:
        pass
    bounds = pen.bounds


def colr_glyph_bounds(
    font: FontRef, gid: UInt16, ppem: Optional[Float32], coords: List[Int16]
) -> Optional[Rect]:
    """Returns the y-up bounding box of `gid` scaled to `ppem` (unscaled font units when `ppem` is
    `None`), preferring the COLR v1 `ClipBox`, otherwise accumulating the transformed outline bounds
    of the painted layers."""
    var colr_opt: Optional[Colr]
    try:
        colr_opt = colr_from_font(font)
    except:
        return None
    if not colr_opt:
        return None
    var colr = colr_opt.value().copy()
    var scale: Float32 = 1.0
    if ppem:
        var size = ppem.value()
        if not isfinite(size) or size <= 0.0:
            return None
        var upem: Float32
        try:
            upem = Float32(font.head().units_per_em)
        except:
            return None
        if upem <= 0.0:
            return None
        scale = size / upem
    if colr.v1_paint_ref(gid):
        var cb = colr.v1_clip_box(gid, coords)
        if cb:
            var c = cb.value()
            var x_min = c.x_min * scale
            var y_min = c.y_min * scale
            var x_max = c.x_max * scale
            var y_max = c.y_max * scale
            if isfinite(x_min) and isfinite(y_min) and isfinite(x_max) and isfinite(y_max):
                return Optional[Rect](Rect(x_min, y_min, x_max, y_max))
            return None

    var rec = ColorRecorder()
    var painted: Bool
    try:
        painted = colr_paint(colr, gid, coords, rec)
    except:
        return None
    if not painted:
        return None

    # Replay the recorded calls with BoundsPainter semantics (see module doc).
    var transforms = List[Affine2D]()
    transforms.append(Affine2D(scale, 0.0, 0.0, scale, 0.0, 0.0))
    var bounds: Optional[Rect] = None
    var scratch = GlyphScratch()
    var cff_scratch = CffScratch()
    for i in range(len(rec.ops)):
        var op = rec.ops[i].copy()
        match op:
            case PaintOp.PushTransform(t):
                var cur = transforms[len(transforms) - 1]
                transforms.append(cur.concat(t))
            case PaintOp.PopTransform():
                if len(transforms) > 1:
                    _ = transforms.pop()
            case PaintOp.PushClipGlyph(g):
                _include_glyph(font, g, coords, transforms[len(transforms) - 1], scratch, cff_scratch, bounds)
            case PaintOp.PushClipBox(cb):
                var t = transforms[len(transforms) - 1]
                var corners = List[Tuple[Float32, Float32]]()
                corners.append((cb.x_min, cb.y_min))
                corners.append((cb.x_max, cb.y_min))
                corners.append((cb.x_max, cb.y_max))
                corners.append((cb.x_min, cb.y_max))
                for k in range(4):
                    var p = t.apply(corners[k][0], corners[k][1])
                    _include_point(bounds, p[0], p[1])
            case PaintOp.FillGlyph(f):
                _include_glyph(font, f.glyph, coords, transforms[len(transforms) - 1], scratch, cff_scratch, bounds)
            case _:
                pass
    return bounds
