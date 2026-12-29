# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/painter.rs, raster.rs and raster/layers.rs (depth-0 and layer paths)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A minimal faithful CPU rasterizer: instances in order, each shaded per pixel through
`shade.boxes_dithered`, cut by the clip alpha, and blended source-over into a Bgra8 target.
Isolated layers draw into their own half-precision target and composite at their end with
opacity, clip fade and `BlendMode`.

Supported kinds: Rect (fill, border ring, per-side widths, slant), Gradient (vertical),
Shadow, Inset, Segment, Triangle, Radial (radial/conic/angled-linear gradient segments), Dashed
(dashed rounded borders and text decorations), Glyph (grayscale atlas masks at rest),
Layer/LayerEnd (unturned, uncached).
Not ported (skipped): Image, Effect, BackdropBlur, turned/affine/cached/spatial layers,
spatial nodes, tile binning/threads, scroll/damage/caches.
"""
from std.math import floor, isfinite, isnan
from rune_paint.types import V4
from rune_cpu_boot.glyph_fill import ATLAS_SIZE, LCD_MEAN_EPSILON, Pow, atlas_coord
from rune_paint.shader_consts import FLAG_ON_THRESHOLD
from rune_paint.instance import Instance, Kind
from rune_cpu_boot.shade import boxes_dithered
from rune_cpu_boot.clip import Clip
from rune_cpu_boot.blend import q, clear_pixel, over_rgba, over_lcd
from rune_cpu_boot.solid import Span, interior, clip_span, clip_row_span, centres, intersect
from rune_cpu_boot.fp16 import f16x4, sanitize_layer_rgba, unit_opacity
from rune_cpu_boot.layers import plan_layers, LayerPlan, I4, HIDDEN, FLAT, RENDER
from rune_core.blend_mode import BlendMode


def _drawable(kind: Kind) -> Bool:
    match kind:
        case Kind.Rect | Kind.Shadow | Kind.Inset | Kind.Gradient | Kind.Segment | Kind.Triangle | Kind.Radial | Kind.Dashed | Kind.Glyph:
            return True
        case Kind.Image | Kind.Layer | Kind.LayerEnd | Kind.Effect | Kind.BackdropBlur:
            return False


struct Canvas(Movable):
    """The Bgra8 target and the stack of open half-precision layer targets (full size, `depth` open)."""
    var buf: List[UInt8]
    var w: Int
    var h: Int
    var layers: List[List[V4]]
    var additive: List[Bool]
    var depth: Int

    def __init__(out self, w: Int, h: Int):
        self.buf = List[UInt8](length=w * h * 4, fill=0)
        self.w = w
        self.h = h
        self.layers = List[List[V4]]()
        self.additive = List[Bool]()
        self.depth = 0

    def open(mut self, additive: Bool, bounds: I4):
        """A layer drawn to its own target begins: a cleared target."""
        if len(self.layers) == self.depth:
            self.layers.append(List[V4](length=self.w * self.h, fill=V4(0)))
            self.additive.append(additive)
        else:
            for y in range(Int(bounds[1]), Int(bounds[3])):
                for x in range(Int(bounds[0]), Int(bounds[2])):
                    self.layers[self.depth][y * self.w + x] = V4(0)
            self.additive[self.depth] = additive
        self.depth += 1

    def put(mut self, x: Int, y: Int, c: V4):
        """Blends premultiplied `c` into pixel `(x, y)` of whatever is being drawn into."""
        if self.depth == 0:
            # Under half a step in every channel it rounds to nothing and leaves the pixel as is.
            if max(max(c[0], c[1]), max(c[2], c[3])) * 255.0 <= 0.5:
                return
            over_rgba(self.buf, (y * self.w + x) * 4, c)
            return
        var cc = f16x4(sanitize_layer_rgba(c))
        var k = Float32(1.0) if self.additive[self.depth - 1] else Float32(1.0) - cc[3]
        var at = y * self.w + x
        var d = self.layers[self.depth - 1][at]
        self.layers[self.depth - 1][at] = f16x4(sanitize_layer_rgba(cc + d * k))

    def put_mode(mut self, x: Int, y: Int, c: V4, mode: BlendMode):
        """Blends premultiplied `c` into pixel `(x, y)` using composite `mode`."""
        if self.depth == 0:
            if mode.preserves_transparent_source() and max(max(c[0], c[1]), max(c[2], c[3])) * 255.0 <= 0.5:
                return
            self.blend_bgra(x, y, c, mode)
            return
        var cc = f16x4(sanitize_layer_rgba(c))
        var at = y * self.w + x
        var d = self.layers[self.depth - 1][at]
        self.layers[self.depth - 1][at] = f16x4(sanitize_layer_rgba(mode.blend_premul_f32(cc, d)))

    def blend_lcd(mut self, x: Int, y: Int, c: V4, k: V4):
        """A subpixel glyph pixel blended by channel into the Bgra8 target (depth 0 only)."""
        over_lcd(self.buf, (y * self.w + x) * 4, c, k)

    def blend_bgra(mut self, x: Int, y: Int, c: V4, mode: BlendMode):
        var at = (y * self.w + x) * 4
        var px = SIMD[DType.uint8, 4](self.buf[at], self.buf[at + 1], self.buf[at + 2], self.buf[at + 3])
        mode.blend_bgra_u8(px, c)
        for k in range(4):
            self.buf[at + k] = px[k]


def _close_layer(mut cv: Canvas, plan: LayerPlan, begin: Instance, rin: I4):
    """The innermost layer ends: its target composited over pixels `rin` of its parent, by its
    opacity, clip and composite `BlendMode`."""
    cv.depth -= 1
    var d = cv.depth
    var r = I4(
        max(max(rin[0], plan.bounds[0]), Int32(0)),
        max(max(rin[1], plan.bounds[1]), Int32(0)),
        min(min(rin[2], plan.bounds[2]), Int32(cv.w)),
        min(min(rin[3], plan.bounds[3]), Int32(cv.h)),
    )
    if r[2] <= r[0] or r[3] <= r[1]:
        return
    var mode = plan.blend_mode
    var stops = begin.layer_fade_stops().or_else(SIMD[DType.float32, 2](0.0, 0.0))
    var clip = Clip.of_stops(begin, stops)
    var opacity = unit_opacity(begin.fill[3])
    var skip_zero = mode.preserves_transparent_source()
    if opacity <= 0.0 and skip_zero:
        return
    var additive = plan.additive
    var eff_mode = mode
    if d > 0 and mode.is_normal() and cv.additive[d - 1]:
        eff_mode = BlendMode.PlusLighter
    var eff_skip = eff_mode.preserves_transparent_source()
    for y in range(Int(r[1]), Int(r[3])):
        var py = Float32(y) + 0.5
        var whole = clip_span(clip, py)
        var row_alpha = Float32(1.0)
        if whole.is_empty():
            var rs = clip_row_span(clip, py)
            whole = rs.span
            if not whole.is_empty():
                row_alpha = clip.vertical_alpha(py)
        if row_alpha <= 0.0 and skip_zero:
            continue
        var row_opacity = opacity if row_alpha == 1.0 else opacity * row_alpha
        var fa = Int(r[2])
        var fb = Int(r[2])
        if not additive:
            var sp = centres(whole, Int(r[0]), Int(r[2]))
            fa = sp[0]
            fb = sp[1]
        # Where the clip is constant across x the composite is each texel by `row_opacity`.
        for x in range(fa, fb):
            var at = y * cv.w + x
            var s = cv.layers[d][at]
            if d == 0:
                if mode.is_normal():
                    var ro = unit_opacity(row_opacity)
                    if ro <= 0.0 or s == V4(0):
                        continue
                    over_rgba(cv.buf, at * 4, s * ro)
                else:
                    var ro = unit_opacity(row_opacity)
                    if ro <= 0.0 and skip_zero:
                        continue
                    if skip_zero and s == V4(0):
                        continue
                    var c: V4
                    if ro <= 0.0:
                        c = V4(0)
                    elif ro == 1.0:
                        c = s
                    else:
                        c = s * ro
                        for k in range(4):
                            if c[k] != c[k]:
                                c[k] = 0.0
                    if skip_zero and c == V4(0):
                        continue
                    cv.blend_bgra(x, y, c, mode)
                continue
            if eff_skip and s == V4(0):
                continue
            var c = sanitize_layer_rgba(s if row_opacity == 1.0 else s * row_opacity)
            if eff_mode.is_normal() and c[3] == 1.0 and row_opacity == 1.0:
                cv.layers[d - 1][at] = c
                continue
            if eff_skip and c == V4(0):
                continue
            var c16 = f16x4(c)
            cv.layers[d - 1][at] = f16x4(sanitize_layer_rgba(eff_mode.blend_premul_f32(c16, cv.layers[d - 1][at])))
        for x in range(Int(r[0]), Int(r[2])):
            if x >= fa and x < fb:
                continue
            var s = cv.layers[d][y * cv.w + x]
            if skip_zero and s == V4(0):
                continue
            var pxc = Float32(x) + 0.5
            if additive:
                s = V4(min(max(s[0], Float32(0.0)), Float32(1.0)), min(max(s[1], Float32(0.0)), Float32(1.0)), min(max(s[2], Float32(0.0)), Float32(1.0)), min(max(s[3], Float32(0.0)), Float32(1.0)))
            var a: Float32
            if pxc >= whole.a and pxc <= whole.b:
                a = row_alpha
            else:
                a = clip.alpha(pxc, py)
            var c = s * opacity * a
            if (not skip_zero) or c != V4(0):
                if mode.is_normal():
                    cv.put(x, y, c)
                else:
                    cv.put_mode(x, y, c, mode)


def paint(
    instances: List[Instance], width: Int, height: Int, clear: V4, dither: Bool = False,
    srgb_blend: Bool = True, glyph_pages: List[List[UInt8]] = List[List[UInt8]](),
    lcd: Bool = False,
) -> List[UInt8]:
    """Paints `instances` into a fresh `width x height` target cleared to the premultiplied RGBA
    `clear`; returns B, G, R, A bytes (row 0 at the top, tightly packed). Glyph pages contain
    row-major coverage bytes with a stride of `ATLAS_SIZE`, indexed by `params[2]`. `lcd` is the
    frame's `Scene::lcd` (subpixel text blends by channel at depth 0)."""
    var cv = Canvas(width, height)
    var px = clear_pixel(clear)
    for k in range(width * height):
        cv.buf[k * 4] = px[0]
        cv.buf[k * 4 + 1] = px[1]
        cv.buf[k * 4 + 2] = px[2]
        cv.buf[k * 4 + 3] = px[3]
    var plan = plan_layers(instances, width, height)
    var gamma = Pow()
    var n = 0
    var count = len(instances)
    while n < count:
        var i = instances[n]
        var k = i.kind()
        if not k:
            n += 1
            continue
        var kind = k.value()
        var p = plan.scope[n]
        if p >= 0 and kind == Kind.Layer:
            ref l = plan.layers[p]
            if l.show == HIDDEN:
                n = min(max(l.end, n), count - 1) + 1
                continue
            if l.show == RENDER:
                cv.open(l.additive, l.bounds)
            n += 1
            continue
        if p >= 0 and kind == Kind.LayerEnd:
            if plan.layers[p].show == RENDER and cv.depth > 0:
                _close_layer(cv, plan.layers[p], instances[plan.layers[p].begin], plan.bounds[n])
            n += 1
            continue
        if not _drawable(kind):
            n += 1
            continue
        var r = plan.bounds[n]
        n += 1
        if r[2] <= r[0] or r[3] <= r[1]:
            continue
        if kind == Kind.Glyph:
            # Filtered (turned or scaled) glyphs are not ported yet.
            if i.params[0] != 0.0 or i.uv[2] > 0.0 or i.radii[3] > 0.0:
                continue
            var page = i.params[2]
            if isnan(page) or page < 0.0:
                page = 0.0
            if page >= Float32(len(glyph_pages)):
                continue
            ref mask = glyph_pages[Int(page)]
            var table = gamma.index(i.params[3])
            if i.radii[0] > FLAG_ON_THRESHOLD:
                gamma.ensure_lcd(table, i.params[3])
                _draw_glyph_lcd(cv, i, r, mask, gamma.tables[table].channel, gamma.tables[table].lcd_mean, lcd)
            else:
                _draw_glyph(cv, i, r, mask, gamma.tables[table].channel)
        else:
            _draw(cv, i, kind, r, dither and cv.depth == 0, srgb_blend)
    return cv.buf.copy()


def _draw_glyph(mut cv: Canvas, i: Instance, r: I4, mask: List[UInt8], gamma: List[Float32]):
    var clip = Clip.of(i)
    var x0 = Int(r[0])
    var tx = atlas_coord(i.uv[0]) + atlas_coord(floor(Float32(x0) + 0.5 - i.rect[0]))
    var offset = tx - x0
    var a = max(x0, -offset)
    var b = min(Int(r[2]), ATLAS_SIZE - offset)
    if b <= a:
        return
    var rows = len(mask) // ATLAS_SIZE
    for y in range(Int(r[1]), Int(r[3])):
        var py = Float32(y) + 0.5
        var ty = atlas_coord(i.uv[1]) + atlas_coord(floor(py - i.rect[1]))
        if ty < 0 or ty >= rows:
            continue
        var whole = clip_span(clip, py)
        var row_alpha = Float32(1.0)
        if whole.is_empty():
            var rs = clip_row_span(clip, py)
            whole = rs.span
            if not whole.is_empty():
                row_alpha = rs.row_alpha
        if row_alpha <= 0.0:
            continue
        var fill_row = i.fill if row_alpha == 1.0 else i.fill * row_alpha
        var row_finite = isfinite(fill_row[0]) and isfinite(fill_row[1]) and isfinite(fill_row[2]) and isfinite(fill_row[3])
        var whole_pixels = centres(whole, a, b)
        for x in range(a, b):
            var v = mask[ty * ATLAS_SIZE + offset + x]
            if v == 0:
                continue
            var cov = gamma[Int(v)]
            if x >= whole_pixels[0] and x < whole_pixels[1]:
                # Whole spans apply the row clip to the fill before multiplying by coverage.
                if cv.depth == 0 or (row_finite and isfinite(cov)):
                    cv.put(x, y, fill_row * cov)
            else:
                var px = Float32(x) + 0.5
                var alpha = row_alpha if px >= whole.a and px <= whole.b else clip.alpha(px, py)
                cv.put(x, y, i.fill * cov * alpha)


def _lcd_texel(mask: List[UInt8], rows: Int, x: Int, y: Int) -> Int:
    """A mask byte, or 0 outside the atlas (glyph.rs `load`)."""
    if x < 0 or y < 0 or x >= ATLAS_SIZE or y >= rows:
        return 0
    return Int(mask[y * ATLAS_SIZE + x])


def _draw_glyph_lcd(
    mut cv: Canvas, i: Instance, r: I4, mask: List[UInt8], channel: List[Float32],
    lcd_mean: List[Float32], subpixel: Bool,
):
    """An unfiltered glyph from its LCD subpixel mask (glyph.rs `glyph_lcd_px`): three texels a
    pixel. At depth 0 of a subpixel frame each channel blends with its own coverage; elsewhere the
    pixel takes the mean coverage in grayscale."""
    var clip = Clip.of(i)
    var uv0 = atlas_coord(i.uv[0])
    var rows = len(mask) // ATLAS_SIZE
    var by_channel = subpixel and cv.depth == 0
    for y in range(Int(r[1]), Int(r[3])):
        var py = Float32(y) + 0.5
        var ty = atlas_coord(i.uv[1]) + atlas_coord(floor(py - i.rect[1]))
        if ty < 0 or ty >= rows:
            continue
        var whole = clip_span(clip, py)
        var row_alpha = Float32(1.0)
        if whole.is_empty():
            var rs = clip_row_span(clip, py)
            whole = rs.span
            if not whole.is_empty():
                row_alpha = rs.row_alpha
        if row_alpha <= 0.0:
            continue
        for x in range(Int(r[0]), Int(r[2])):
            var px = Float32(x) + 0.5
            var tx = uv0 + atlas_coord(floor(px - i.rect[0])) * 3
            var c0 = _lcd_texel(mask, rows, tx, ty)
            var c1 = _lcd_texel(mask, rows, tx + 1, ty)
            var c2 = _lcd_texel(mask, rows, tx + 2, ty)
            if c0 == 0 and c1 == 0 and c2 == 0:
                continue
            var a = row_alpha if (px >= whole.a and px <= whole.b) else clip.alpha(px, py)
            var mean = lcd_mean[c0 + c1 + c2]
            var kc = V4(channel[c0], channel[c1], channel[c2], 0.0)
            if by_channel:
                if not (mean >= LCD_MEAN_EPSILON):
                    continue
                var f = i.fill * a
                cv.blend_lcd(
                    x, y,
                    V4(f[0] * kc[0], f[1] * kc[1], f[2] * kc[2], f[3] * mean),
                    V4(f[3] * kc[0], f[3] * kc[1], f[3] * kc[2], 0.0),
                )
            else:
                cv.put(x, y, i.fill * mean * a)


def _draw(mut cv: Canvas, i: Instance, kind: Kind, r: I4, dither: Bool, srgb_blend: Bool):
    var clip = Clip.of(i)
    var shaded = kind == Kind.Rect or kind == Kind.Gradient or kind == Kind.Radial
    var solid = interior(i) if (kind == Kind.Rect or kind == Kind.Gradient) else None
    if dither and kind == Kind.Gradient:
        solid = None
    var gradient_row = kind == Kind.Gradient and i.params[0] <= 0.0 and not dither
    for y in range(Int(r[1]), Int(r[3])):
        var py = Float32(y) + 0.5
        # Where the clip is whole on this row, or constant across x (a vertical fade).
        var whole = Span.empty()
        var row_alpha = Float32(1.0)
        var ia = Int(r[2])
        var ib = Int(r[2])
        if shaded:
            whole = clip_span(clip, py)
            if whole.is_empty():
                var rs = clip_row_span(clip, py)
                whole = rs.span
                if not whole.is_empty():
                    row_alpha = clip.vertical_alpha(py)
            if row_alpha <= 0.0:
                continue
            if solid:
                var sp = centres(intersect(solid.value().span(py), whole), Int(r[0]), Int(r[2]))
                ia = sp[0]
                ib = sp[1]
        var span_c = i.fill
        if gradient_row:
            var t = min(max((py - i.rect[1]) / max(i.rect[3], Float32(1.0)), Float32(0.0)), Float32(1.0))
            span_c = i.fill * (1.0 - t) + i.uv * t
        if row_alpha != 1.0:
            span_c = span_c * row_alpha
        for x in range(Int(r[0]), Int(r[2])):
            var pxc = Float32(x) + 0.5
            if x >= ia and x < ib:
                cv.put(x, y, span_c)
                continue
            var c = boxes_dithered(i, kind, pxc, py, dither, srgb_blend)
            if c[0] == 0.0 and c[1] == 0.0 and c[2] == 0.0 and c[3] == 0.0:
                continue
            var a: Float32
            if shaded and pxc >= whole.a and pxc <= whole.b:
                a = row_alpha
            else:
                a = clip.alpha(pxc, py)
            if a > 0.0:
                cv.put(x, y, c * a)
