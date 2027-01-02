# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/colr.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rasterize COLR v0/v1 paint operations into premultiplied RGBA8 pixels.

Scratch is owned by each call. This keeps the Mojo implementation single-threaded and avoids
thread-local state, which Mojo 1.3 does not provide for this package.
"""

from std.math import abs, atan2, ceil, floor, isfinite, sqrt
from rune_font.be import Rect, Tag
from rune_font.cff import CffScratch
from rune_font.color.mod import (
    Affine2D,
    Brush,
    Cpal,
    ClipBox,
    ColorRecorder,
    ColorStop,
    CompositeMode,
    Extend,
    PaintOp,
    colr_glyph_bounds,
    colr_paint_glyph,
)
from rune_font.glyf import GlyphScratch
from rune_font.outline import OutlineSink
from rune_font.outline_glyph import outline_glyph
from rune_font.sfnt import FontRef
from rune_image.pixels.mod import Pixels, pixels_from_rgba
from rune_svg.aaa.raster import (
    Scratch,
    fill_style,
    mask_opts,
    render_vec,
    source_commands,
)
from rune_svg.geom import (
    CMD_CLOSE,
    CMD_CURVE_TO,
    CMD_LINE_TO,
    CMD_MOVE_TO,
    CMD_QUAD_TO,
    FILL_NON_ZERO,
    Command,
    Placement,
    Point,
)

comptime Pixel = SIMD[DType.float32, 4]
comptime MAX_GLYPH_DIM: Int = 1024


@fieldwise_init
struct LayerBuffer(Movable):
    var pixels: List[Pixel]
    var mode: CompositeMode


struct OutlinePen(Movable, OutlineSink):
    var transform: Affine2D
    var commands: List[Command]

    def __init__(out self, transform: Affine2D):
        self.transform = transform
        self.commands = List[Command]()

    def _point(self, x: Float32, y: Float32) -> Point:
        var p = self.transform.apply(x, y)
        return Point(p[0], p[1])

    def move_to(mut self, x: Float32, y: Float32):
        self.commands.append(
            Command(CMD_MOVE_TO, self._point(x, y), Point.zero(), Point.zero())
        )

    def line_to(mut self, x: Float32, y: Float32):
        self.commands.append(
            Command(CMD_LINE_TO, self._point(x, y), Point.zero(), Point.zero())
        )

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.commands.append(
            Command(
                CMD_QUAD_TO,
                self._point(cx, cy),
                self._point(x, y),
                Point.zero(),
            )
        )

    def curve_to(
        mut self,
        c1x: Float32,
        c1y: Float32,
        c2x: Float32,
        c2y: Float32,
        x: Float32,
        y: Float32,
    ):
        self.commands.append(
            Command(
                CMD_CURVE_TO,
                self._point(c1x, c1y),
                self._point(c2x, c2y),
                self._point(x, y),
            )
        )

    def close(mut self):
        self.commands.append(
            Command(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero())
        )


def _concat(a: Affine2D, b: Affine2D) -> Affine2D:
    return Affine2D(
        a.xx * b.xx + a.xy * b.yx,
        a.yx * b.xx + a.yy * b.yx,
        a.xx * b.xy + a.xy * b.yy,
        a.yx * b.xy + a.yy * b.yy,
        a.xx * b.dx + a.xy * b.dy + a.dx,
        a.yx * b.dx + a.yy * b.dy + a.dy,
    )


def _invert(t: Affine2D) -> Optional[Affine2D]:
    var det = t.xx * t.yy - t.xy * t.yx
    if abs(det) < 1e-12:
        return None
    var xx = t.yy / det
    var xy = -t.xy / det
    var yx = -t.yx / det
    var yy = t.xx / det
    return Optional[Affine2D](
        Affine2D(
            xx, yx, xy, yy, -(xx * t.dx + xy * t.dy), -(yx * t.dx + yy * t.dy)
        )
    )


def _outline_path(
    font: FontRef,
    glyph: UInt16,
    coords: List[Int16],
    transform: Affine2D,
    mut glyph_scratch: GlyphScratch,
    mut cff_scratch: CffScratch,
) -> List[Command]:
    var pen = OutlinePen(transform)
    try:
        _ = outline_glyph(
            font, glyph, coords.copy(), glyph_scratch, cff_scratch, pen
        )
    except:
        pass
    return pen.commands.copy()


def _mask_path(
    commands: List[Command], width: Int, height: Int, mut scratch: Scratch
) -> List[UInt8]:
    var mask = List[UInt8]()
    if len(commands) == 0 or width <= 0 or height <= 0:
        return mask^
    var opts = mask_opts(fill_style(FILL_NON_ZERO))
    opts.has_size = True
    opts.width = width
    opts.height = height
    _ = render_vec(source_commands(commands), opts, scratch, mask)
    return mask^


def _clip_box_path(box: ClipBox, transform: Affine2D) -> List[Command]:
    var points: List[Tuple[Float32, Float32]] = [
        (box.x_min, box.y_min),
        (box.x_max, box.y_min),
        (box.x_max, box.y_max),
        (box.x_min, box.y_max),
    ]
    var out = List[Command]()
    for i in range(4):
        var p = transform.apply(points[i][0], points[i][1])
        var kind = CMD_MOVE_TO if i == 0 else CMD_LINE_TO
        out.append(Command(kind, Point(p[0], p[1]), Point.zero(), Point.zero()))
    out.append(Command(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()))
    return out^


def _combine_clip(
    mut clips: List[List[Float32]], mask: List[UInt8], count: Int
):
    var combined = List[Float32](length=count, fill=0.0)
    var under = clips[len(clips) - 1].copy()
    for i in range(count):
        if i < len(mask):
            combined[i] = under[i] * Float32(mask[i]) / 255.0
    clips.append(combined^)


def _palette_color(
    palette: List[UInt8], index: UInt16, alpha: Float32
) -> Pixel:
    if index == 0xFFFF:
        return Pixel(0.0, 0.0, 0.0, alpha)
    var base = Int(index) * 4
    if base + 3 >= len(palette):
        return Pixel(0.0, 0.0, 0.0, alpha)
    var a = Float32(palette[base + 3]) / 255.0 * alpha
    return Pixel(
        Float32(palette[base + 2]) / 255.0 * a,
        Float32(palette[base + 1]) / 255.0 * a,
        Float32(palette[base]) / 255.0 * a,
        a,
    )


def _extend_t(extend: Extend, t: Float32) -> Float32:
    match extend:
        case Extend.Pad:
            return min(max(t, 0.0), 1.0)
        case Extend.Repeat:
            return t - floor(t)
        case Extend.Reflect:
            var m = t - floor(t / 2.0) * 2.0
            return 2.0 - m if m > 1.0 else m


def _stop_color(
    palette: List[UInt8], stops: List[ColorStop], extend: Extend, t_in: Float32
) -> Pixel:
    if len(stops) == 0:
        return Pixel(0.0)
    var t = _extend_t(extend, t_in)
    var first = stops[0]
    if t <= first.stop_offset:
        return _palette_color(palette, first.palette_index, first.alpha)
    for i in range(len(stops) - 1):
        var a = stops[i]
        var b = stops[i + 1]
        if t <= b.stop_offset:
            var pa = _palette_color(palette, a.palette_index, a.alpha)
            var pb = _palette_color(palette, b.palette_index, b.alpha)
            var den = max(b.stop_offset - a.stop_offset, 1e-6)
            var k = (t - a.stop_offset) / den
            return pa + (pb - pa) * k
    var last = stops[len(stops) - 1]
    return _palette_color(palette, last.palette_index, last.alpha)


def _gradient_color(
    palette: List[UInt8], stops: List[ColorStop], extend: Extend, t: Float32
) -> Pixel:
    """Use the same 64-entry premultiplied color-line lookup as the Rust rasterizer.
    """
    var u = _extend_t(extend, t)
    var index = Int(u * 63.0 + 0.5).clamp(0, 63)
    return _stop_color(palette, stops, Extend.Pad, Float32(index) / 63.0)


def _brush_color(
    brush: Brush, palette: List[UInt8], inv: Affine2D, x: Float32, y: Float32
) -> Pixel:
    match brush:
        case Brush.Solid(s):
            return _palette_color(palette, s.palette_index, s.alpha)
        case Brush.LinearGradient(g):
            var dx = g.p1.x - g.p0.x
            var dy = g.p1.y - g.p0.y
            var den = max(dx * dx + dy * dy, 1e-12)
            var p = inv.apply(x, y)
            var t = ((p[0] - g.p0.x) * dx + (p[1] - g.p0.y) * dy) / den
            return _gradient_color(palette, g.color_stops, g.extend, t)
        case Brush.RadialGradient(g):
            var dcx = g.c1.x - g.c0.x
            var dcy = g.c1.y - g.c0.y
            var dr = g.r1 - g.r0
            var p = inv.apply(x, y)
            var px = p[0] - g.c0.x
            var py = p[1] - g.c0.y
            var a = dcx * dcx + dcy * dcy - dr * dr
            var b0 = px * dcx + py * dcy + g.r0 * dr
            var c = px * px + py * py - g.r0 * g.r0
            var t: Float32 = 0.0
            if abs(a) < 1e-6:
                var den = 2.0 * b0
                if abs(den) >= 1e-6:
                    t = c / den
            else:
                var disc = b0 * b0 - a * c
                if disc >= 0.0:
                    var root = sqrt(disc)
                    var t0 = (b0 + root) / a
                    var t1 = (b0 - root) / a
                    if g.r0 + t0 * dr >= 0.0:
                        t = t0
                    elif g.r0 + t1 * dr >= 0.0:
                        t = t1
            return _gradient_color(palette, g.color_stops, g.extend, t)
        case Brush.SweepGradient(g):
            var p = inv.apply(x, y)
            var angle = -atan2(p[1] - g.c0.y, p[0] - g.c0.x) * (
                180.0 / 3.141592653589793
            )
            angle = angle - floor(angle / 360.0) * 360.0
            var span = g.end_angle - g.start_angle
            var t: Float32 = 0.0
            if abs(span) > 1e-6:
                t = (angle - g.start_angle) / span
            return _gradient_color(palette, g.color_stops, g.extend, t)


def _blend_over(mut dst: List[Pixel], at: Int, src: Pixel, coverage: Float32):
    var alpha = src[3] * coverage
    var keep = 1.0 - alpha
    dst[at] = Pixel(
        src[0] * coverage + dst[at][0] * keep,
        src[1] * coverage + dst[at][1] * keep,
        src[2] * coverage + dst[at][2] * keep,
        alpha + dst[at][3] * keep,
    )


def _fill(
    mut dst: List[Pixel],
    clip: List[Float32],
    brush: Brush,
    transform: Affine2D,
    palette: List[UInt8],
    width: Int,
    height: Int,
):
    var inv = _invert(transform)
    if not inv:
        return
    for y in range(height):
        for x in range(width):
            var at = y * width + x
            var coverage = clip[at]
            if coverage > 0.0:
                var color = _brush_color(
                    brush,
                    palette,
                    inv.value(),
                    Float32(x) + 0.5,
                    Float32(y) + 0.5,
                )
                _blend_over(dst, at, color, coverage)


def _composite(mode: CompositeMode, src: Pixel, dst: Pixel) -> Pixel:
    var sa = src[3]
    var da = dst[3]
    match mode:
        case CompositeMode.Clear:
            return Pixel(0.0)
        case CompositeMode.Src:
            return src
        case CompositeMode.Dest:
            return dst
        case CompositeMode.DestOver:
            return Pixel(
                dst[0] + src[0] * (1.0 - da),
                dst[1] + src[1] * (1.0 - da),
                dst[2] + src[2] * (1.0 - da),
                da + sa * (1.0 - da),
            )
        case CompositeMode.SrcIn:
            return src * da
        case CompositeMode.DestIn:
            return dst * sa
        case CompositeMode.SrcOut:
            return src * (1.0 - da)
        case CompositeMode.DestOut:
            return dst * (1.0 - sa)
        case CompositeMode.SrcAtop:
            return Pixel(
                src[0] * da + dst[0] * (1.0 - sa),
                src[1] * da + dst[1] * (1.0 - sa),
                src[2] * da + dst[2] * (1.0 - sa),
                da,
            )
        case CompositeMode.DestAtop:
            return Pixel(
                dst[0] * sa + src[0] * (1.0 - da),
                dst[1] * sa + src[1] * (1.0 - da),
                dst[2] * sa + src[2] * (1.0 - da),
                sa,
            )
        case CompositeMode.Xor:
            return src * (1.0 - da) + dst * (1.0 - sa)
        case CompositeMode.Plus:
            return Pixel(
                min(src[0] + dst[0], 1.0),
                min(src[1] + dst[1], 1.0),
                min(src[2] + dst[2], 1.0),
                min(src[3] + dst[3], 1.0),
            )
        case CompositeMode.Screen:
            return src + dst - src * dst
        case CompositeMode.Multiply:
            return Pixel(
                src[0] * dst[0] + src[0] * (1.0 - da) + dst[0] * (1.0 - sa),
                src[1] * dst[1] + src[1] * (1.0 - da) + dst[1] * (1.0 - sa),
                src[2] * dst[2] + src[2] * (1.0 - da) + dst[2] * (1.0 - sa),
                sa + da - sa * da,
            )
        case _:
            return src + dst * (1.0 - sa)


def rasterize_rgba(
    font: FontRef, glyph: Int, size: Float32, coords: List[Int16]
) -> Optional[Tuple[List[UInt8], Placement]]:
    if glyph < 0 or glyph > 65535 or not isfinite(size) or size <= 0.0:
        return None
    var gid = UInt16(glyph)
    var upem: Float32
    var head: Optional[Rect]
    try:
        upem = Float32(font.head().units_per_em)
        if upem <= 0.0:
            return None
        head = colr_glyph_bounds(
            font, gid, Optional[Float32](size), coords.copy()
        )
    except:
        return None
    if not head:
        var advance = font.advance_width_at(
            gid, Optional[Float32](size), coords.copy()
        )
        if not advance:
            return None
        head = Optional[Rect](Rect(0.0, -0.25 * size, advance.value(), size))
    var bounds = head.value()
    var left_f = floor(bounds.x_min)
    var top_f = ceil(bounds.y_max)
    var right_f = ceil(bounds.x_max)
    var bottom_f = floor(bounds.y_min)
    if not (
        isfinite(left_f)
        and isfinite(top_f)
        and isfinite(right_f)
        and isfinite(bottom_f)
    ):
        return None
    var width_f = right_f - left_f
    var height_f = top_f - bottom_f
    if (
        width_f <= 0.0
        or height_f <= 0.0
        or width_f > Float32(MAX_GLYPH_DIM)
        or height_f > Float32(MAX_GLYPH_DIM)
        or Float64(left_f) < -2147483648.0
        or Float64(top_f) > 2147483647.0
        or Float64(bottom_f) < -2147483648.0
        or Float64(right_f) > 2147483647.0
    ):
        return None
    var left = Int(left_f)
    var top = Int(top_f)
    var width = Int(width_f)
    var height = Int(height_f)

    var rec = ColorRecorder()
    var painted: Bool
    try:
        painted = colr_paint_glyph(font, gid, coords.copy(), rec)
    except:
        return None
    if not painted:
        return None
    var palette = List[UInt8]()
    try:
        var cpal = Cpal.parse(font.expect_table(Tag(0x4350414C)))
        var p = cpal.palette_slice(0)
        if p:
            palette = p.take()
    except:
        pass

    var count = width * height
    var layers = List[LayerBuffer]()
    layers.append(
        LayerBuffer(
            List[Pixel](length=count, fill=Pixel(0.0)), CompositeMode.SrcOver
        )
    )
    var clips = List[List[Float32]]()
    clips.append(List[Float32](length=count, fill=1.0))
    var transforms = List[Affine2D]()
    var scale = size / upem
    transforms.append(
        Affine2D(scale, 0.0, 0.0, -scale, -Float32(left), Float32(top))
    )
    var glyph_scratch = GlyphScratch()
    var cff_scratch = CffScratch()
    var raster_scratch = Scratch()

    for i in range(len(rec.ops)):
        var op = rec.ops[i].copy()
        match op:
            case PaintOp.PushTransform(transform):
                transforms.append(
                    _concat(transforms[len(transforms) - 1], transform)
                )
            case PaintOp.PopTransform():
                if len(transforms) > 1:
                    _ = transforms.pop()
            case PaintOp.PushClipGlyph(clip_gid):
                var commands = _outline_path(
                    font,
                    clip_gid,
                    coords,
                    transforms[len(transforms) - 1],
                    glyph_scratch,
                    cff_scratch,
                )
                var mask = _mask_path(commands, width, height, raster_scratch)
                _combine_clip(clips, mask, count)
            case PaintOp.PushClipBox(box):
                var commands = _clip_box_path(
                    box, transforms[len(transforms) - 1]
                )
                var mask = _mask_path(commands, width, height, raster_scratch)
                _combine_clip(clips, mask, count)
            case PaintOp.PopClip():
                if len(clips) > 1:
                    _ = clips.pop()
            case PaintOp.Fill(brush):
                var layer_index = len(layers) - 1
                _fill(
                    layers[layer_index].pixels,
                    clips[len(clips) - 1],
                    brush,
                    transforms[len(transforms) - 1],
                    palette,
                    width,
                    height,
                )
            case PaintOp.FillGlyph(fill_glyph):
                var commands = _outline_path(
                    font,
                    fill_glyph.glyph,
                    coords,
                    transforms[len(transforms) - 1],
                    glyph_scratch,
                    cff_scratch,
                )
                var mask = _mask_path(commands, width, height, raster_scratch)
                var local_clip = List[Float32](length=count, fill=0.0)
                var under = clips[len(clips) - 1].copy()
                for p in range(count):
                    if p < len(mask):
                        local_clip[p] = under[p] * Float32(mask[p]) / 255.0
                var brush_transform = transforms[len(transforms) - 1]
                if fill_glyph.brush_transform:
                    brush_transform = _concat(
                        brush_transform, fill_glyph.brush_transform.value()
                    )
                var layer_index = len(layers) - 1
                _fill(
                    layers[layer_index].pixels,
                    local_clip,
                    fill_glyph.brush,
                    brush_transform,
                    palette,
                    width,
                    height,
                )
            case PaintOp.PushLayer(mode):
                layers.append(
                    LayerBuffer(
                        List[Pixel](length=count, fill=Pixel(0.0)), mode
                    )
                )
            case PaintOp.PopLayer():
                if len(layers) > 1:
                    var top = layers.pop()
                    var under_index = len(layers) - 1
                    for p in range(count):
                        layers[under_index].pixels[p] = _composite(
                            top.mode,
                            top.pixels[p],
                            layers[under_index].pixels[p],
                        )

    var rgba = List[UInt8](length=count * 4, fill=0)
    for p in range(count):
        var pixel = layers[0].pixels[p]
        for channel in range(4):
            rgba[p * 4 + channel] = UInt8(
                Int(min(max(pixel[channel], 0.0), 1.0) * 255.0 + 0.5)
            )
    return Optional[Tuple[List[UInt8], Placement]](
        (
            rgba^,
            Placement(Int32(left), Int32(top), UInt32(width), UInt32(height)),
        )
    )


def rasterize(
    font: FontRef, glyph: Int, size: Float32, coords: List[Int16]
) -> Optional[Tuple[Pixels, Placement]]:
    var result = rasterize_rgba(font, glyph, size, coords)
    if not result:
        return None
    var frame = result.take()
    var pixels = pixels_from_rgba(
        Int(frame[1].width), Int(frame[1].height), frame[0].copy()
    )
    return Optional[Tuple[Pixels, Placement]]((pixels^, frame[1]))
