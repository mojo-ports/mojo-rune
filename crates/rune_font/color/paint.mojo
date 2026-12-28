# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/paint.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""COLR v1 paint graph: gradient extend and composite modes, color lines, clip boxes, affine
transforms, and the `Paint` node decoder (formats 1 to 32 with variation deltas).

Deviations from upstream:
- Rust borrows table bytes (`&'a [u8]`). Here nodes are addressed by absolute byte offset into the
  owned COLR table bytes, which the caller passes to each function. `ColorLine` owns a copy of its
  stop records (small).
- Rust `Option`/`Result` map to `Optional` and `raises`. Every table read failure in `decode_paint`
  raises `invalid_table(COLR)`, as upstream maps `?` to `FontError::InvalidTable(COLR)`.
- Rust `FontError` variants map to the message strings in `rune_font.be`: `UnsupportedFormat` to
  `ERR_UNSUPPORTED`, `Overflow` to `ERR_OVERFLOW`.
"""
from rune_font.be import (
    ERR_UNSUPPORTED,
    Tag,
    f2dot14_to_f32,
    fixed_to_f32,
    i16_at,
    invalid_table,
    slice_at,
    u8_at,
    u16_at,
    u24_at,
    u32_at,
)
from rune_font.hvar import DeltaSetIndexMap, ItemVariationStore


comptime COLR_TAG = Tag(0x434F4C52)
comptime F2DOT14_SCALE: Float32 = 1.0 / 16384.0
comptime FIXED_SCALE: Float32 = 1.0 / 65536.0
comptime NO_VARIATION_INDEX: UInt32 = 0xFFFF_FFFF


enum Extend(Copyable, Equatable, ImplicitlyCopyable):
    case Pad
    case Repeat
    case Reflect


enum CompositeMode(Copyable, Equatable, ImplicitlyCopyable):
    case Clear
    case Src
    case Dest
    case SrcOver
    case DestOver
    case SrcIn
    case DestIn
    case SrcOut
    case DestOut
    case SrcAtop
    case DestAtop
    case Xor
    case Plus
    case Screen
    case Overlay
    case Darken
    case Lighten
    case ColorDodge
    case ColorBurn
    case HardLight
    case SoftLight
    case Difference
    case Exclusion
    case Multiply
    case HslHue
    case HslSaturation
    case HslColor
    case HslLuminosity


def composite_mode_from_u8(v: UInt8) -> Optional[CompositeMode]:
    """Maps the raw `PaintComposite` mode byte (0..=27) to its mode; `None` otherwise."""
    if v == 0:
        return CompositeMode.Clear
    if v == 1:
        return CompositeMode.Src
    if v == 2:
        return CompositeMode.Dest
    if v == 3:
        return CompositeMode.SrcOver
    if v == 4:
        return CompositeMode.DestOver
    if v == 5:
        return CompositeMode.SrcIn
    if v == 6:
        return CompositeMode.DestIn
    if v == 7:
        return CompositeMode.SrcOut
    if v == 8:
        return CompositeMode.DestOut
    if v == 9:
        return CompositeMode.SrcAtop
    if v == 10:
        return CompositeMode.DestAtop
    if v == 11:
        return CompositeMode.Xor
    if v == 12:
        return CompositeMode.Plus
    if v == 13:
        return CompositeMode.Screen
    if v == 14:
        return CompositeMode.Overlay
    if v == 15:
        return CompositeMode.Darken
    if v == 16:
        return CompositeMode.Lighten
    if v == 17:
        return CompositeMode.ColorDodge
    if v == 18:
        return CompositeMode.ColorBurn
    if v == 19:
        return CompositeMode.HardLight
    if v == 20:
        return CompositeMode.SoftLight
    if v == 21:
        return CompositeMode.Difference
    if v == 22:
        return CompositeMode.Exclusion
    if v == 23:
        return CompositeMode.Multiply
    if v == 24:
        return CompositeMode.HslHue
    if v == 25:
        return CompositeMode.HslSaturation
    if v == 26:
        return CompositeMode.HslColor
    if v == 27:
        return CompositeMode.HslLuminosity
    return None


def composite_mode_to_u8(mode: CompositeMode) -> UInt8:
    """Inverse of `composite_mode_from_u8` (Rust `mode as u8`)."""
    var modes = all_composite_modes()
    for i in range(len(modes)):
        if modes[i] == mode:
            return UInt8(i)
    return 0


def all_composite_modes() -> List[CompositeMode]:
    var out = List[CompositeMode]()
    for v in range(28):
        out.append(composite_mode_from_u8(UInt8(v)).value())
    return out^


@fieldwise_init
struct ColorStop(Copyable, ImplicitlyCopyable):
    """Single stop in a `COLR` v1 gradient color line."""
    var stop_offset: Float32
    var palette_index: UInt16
    var alpha: Float32


@fieldwise_init
struct ClipBox(Copyable, ImplicitlyCopyable):
    """Axis-aligned `COLR` v1 clip box in font units."""
    var x_min: Float32
    var y_min: Float32
    var x_max: Float32
    var y_max: Float32


@fieldwise_init
struct Affine2D(Copyable, ImplicitlyCopyable):
    """2D affine matrix (`Affine2x3`) decoded from `COLR` v1 `PaintTransform`."""
    var xx: Float32
    var yx: Float32
    var xy: Float32
    var yy: Float32
    var dx: Float32
    var dy: Float32

    @staticmethod
    def identity() -> Affine2D:
        return Affine2D(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)

    def concat(self, rhs: Affine2D) -> Affine2D:
        """Returns `self` composed after `rhs` (`rhs` is applied first)."""
        return Affine2D(
            self.xx * rhs.xx + self.xy * rhs.yx,
            self.yx * rhs.xx + self.yy * rhs.yx,
            self.xx * rhs.xy + self.xy * rhs.yy,
            self.yx * rhs.xy + self.yy * rhs.yy,
            self.xx * rhs.dx + self.xy * rhs.dy + self.dx,
            self.yx * rhs.dx + self.yy * rhs.dy + self.dy,
        )

    def apply(self, x: Float32, y: Float32) -> Tuple[Float32, Float32]:
        """Applies this transform to point `(x, y)`."""
        return (
            self.xx * x + self.xy * y + self.dx,
            self.yx * x + self.yy * y + self.dy,
        )


@fieldwise_init
struct PaintRef(Copyable, ImplicitlyCopyable, Equatable):
    """Opaque reference to a `COLR` v1 `Paint` node: absolute byte offset in the COLR table."""
    var offset: Int

    def __eq__(self, o: PaintRef) -> Bool:
        return self.offset == o.offset


# --- Bounds-checked big-endian reads that raise `invalid_table(COLR)` (upstream `?` in decode). ---


def rd_u8(d: List[UInt8], off: Int) raises -> UInt8:
    var v = u8_at(d, off)
    if not v:
        raise invalid_table(COLR_TAG)
    return v.value()


def rd_u16(d: List[UInt8], off: Int) raises -> UInt16:
    var v = u16_at(d, off)
    if not v:
        raise invalid_table(COLR_TAG)
    return v.value()


def rd_i16f(d: List[UInt8], off: Int) raises -> Float32:
    """Signed 16-bit read as `i16 as f32` (Rust)."""
    var v = i16_at(d, off)
    if not v:
        raise invalid_table(COLR_TAG)
    return Float32(v.value())


def rd_u16f(d: List[UInt8], off: Int) raises -> Float32:
    """Unsigned 16-bit read as `u16 as f32` (Rust)."""
    return Float32(rd_u16(d, off))


def rd_u24(d: List[UInt8], off: Int) raises -> Int:
    var v = u24_at(d, off)
    if not v:
        raise invalid_table(COLR_TAG)
    return Int(v.value())


def rd_u32(d: List[UInt8], off: Int) raises -> UInt32:
    var v = u32_at(d, off)
    if not v:
        raise invalid_table(COLR_TAG)
    return v.value()


def rd_f2(d: List[UInt8], off: Int) raises -> Float32:
    """F2Dot14 read as f32 (Rust `F2Dot14::to_f32`)."""
    var v = u16_at(d, off)
    if not v:
        raise invalid_table(COLR_TAG)
    return f2dot14_to_f32(Int16(Int(v.value()) - (0x10000 if Int(v.value()) >= 0x8000 else 0)))


def rd_fixed(d: List[UInt8], off: Int) raises -> Float32:
    """16.16 Fixed read as f32 (Rust `Fixed::to_f32`)."""
    var v = u32_at(d, off)
    if not v:
        raise invalid_table(COLR_TAG)
    var raw = Int(v.value())
    return fixed_to_f32(Int32(raw - (0x100000000 if raw >= 0x80000000 else 0)))


def var_delta(
    vim: Optional[DeltaSetIndexMap],
    ivs: Optional[ItemVariationStore],
    base: UInt32,
    idx: UInt32,
    coords: List[Int16],
) -> Float32:
    """Variation delta for `base + idx` at normalized `coords` (0.0 when absent)."""
    if base == NO_VARIATION_INDEX or len(coords) == 0:
        return 0.0
    if not ivs:
        return 0.0
    if base > UInt32(0xFFFF_FFFF) - idx:
        return 0.0
    var raw = base + idx
    var outer: UInt16
    var inner: UInt16
    if vim:
        var pair = vim.value().get(raw)
        outer = pair[0]
        inner = pair[1]
    else:
        outer = UInt16(raw >> 16)
        inner = UInt16(raw & 0xFFFF)
    return ivs.value().compute_delta(outer, inner, coords)


def pr_dv(
    vim: Optional[DeltaSetIndexMap],
    ivs: Optional[ItemVariationStore],
    base: Optional[UInt32],
    idx: UInt32,
    scale: Float32,
    coords: List[Int16],
) -> Float32:
    if base:
        return var_delta(vim, ivs, base.value(), idx, coords) * scale
    return 0.0


def pr_vb(d: List[UInt8], p: Int, pos: Int, is_var: Bool) raises -> Optional[UInt32]:
    if is_var:
        return Optional[UInt32](rd_u32(d, p + pos))
    return None


@fieldwise_init
struct ColorLine(Copyable):
    """Borrowed `COLR` v1 `ColorLine` / `VarColorLine` descriptor (owns a copy of its stops)."""
    var extend: Extend
    var stops: List[UInt8]
    var count: Int
    var variable: Bool
    var var_index_map: Optional[DeltaSetIndexMap]
    var ivs: Optional[ItemVariationStore]

    def len(self) -> Int:
        """Returns the number of gradient color stops."""
        return self.count

    def is_empty(self) -> Bool:
        """Returns `True` when the color line contains zero stops."""
        return self.count == 0

    def get(self, index: Int, coords: List[Int16]) raises -> Optional[ColorStop]:
        """Decodes stop `index` applying variation deltas at `coords` when variable."""
        if index >= self.count:
            return None
        var stride = 10 if self.variable else 6
        var base = index * stride
        var stop_offset = rd_f2(self.stops, base)
        var palette_index = rd_u16(self.stops, base + 2)
        var alpha = rd_f2(self.stops, base + 4)
        if self.variable:
            var vbase = rd_u32(self.stops, base + 6)
            stop_offset += var_delta(self.var_index_map, self.ivs, vbase, 0, coords) * F2DOT14_SCALE
            alpha += var_delta(self.var_index_map, self.ivs, vbase, 1, coords) * F2DOT14_SCALE
        return ColorStop(stop_offset, palette_index, alpha)


@fieldwise_init
struct SolidPaint(Copyable, ImplicitlyCopyable):
    var palette_index: UInt16
    var alpha: Float32


@fieldwise_init
struct LinearPaint(Copyable):
    var color_line: ColorLine
    var x0: Float32
    var y0: Float32
    var x1: Float32
    var y1: Float32
    var x2: Float32
    var y2: Float32


@fieldwise_init
struct RadialPaint(Copyable):
    var color_line: ColorLine
    var x0: Float32
    var y0: Float32
    var r0: Float32
    var x1: Float32
    var y1: Float32
    var r1: Float32


@fieldwise_init
struct SweepPaint(Copyable):
    var color_line: ColorLine
    var cx: Float32
    var cy: Float32
    var start_angle: Float32
    var end_angle: Float32


@fieldwise_init
struct GlyphPaint(Copyable, ImplicitlyCopyable):
    var paint: PaintRef
    var glyph: UInt16


@fieldwise_init
struct ColrGlyphPaint(Copyable, ImplicitlyCopyable):
    var glyph: UInt16


@fieldwise_init
struct TransformPaint(Copyable, ImplicitlyCopyable):
    var paint: PaintRef
    var affine: Affine2D


@fieldwise_init
struct TranslatePaint(Copyable, ImplicitlyCopyable):
    var paint: PaintRef
    var dx: Float32
    var dy: Float32


@fieldwise_init
struct ScalePaint(Copyable, ImplicitlyCopyable):
    var paint: PaintRef
    var sx: Float32
    var sy: Float32
    var cx: Float32
    var cy: Float32


@fieldwise_init
struct RotatePaint(Copyable, ImplicitlyCopyable):
    var paint: PaintRef
    var angle: Float32
    var cx: Float32
    var cy: Float32


@fieldwise_init
struct SkewPaint(Copyable, ImplicitlyCopyable):
    var paint: PaintRef
    var x_skew: Float32
    var y_skew: Float32
    var cx: Float32
    var cy: Float32


@fieldwise_init
struct CompositePaint(Copyable, ImplicitlyCopyable):
    var source: PaintRef
    var mode: CompositeMode
    var backdrop: PaintRef


@fieldwise_init
struct ColrLayersPaint(Copyable, ImplicitlyCopyable):
    var first_layer_index: UInt32
    var num_layers: UInt8


union Paint(Copyable):
    """Decoded `COLR` v1 `Paint` node (formats 1 through 32, variation deltas applied)."""
    case ColrLayers(ColrLayersPaint)
    case Solid(SolidPaint)
    case LinearGradient(LinearPaint)
    case RadialGradient(RadialPaint)
    case SweepGradient(SweepPaint)
    case Glyph(GlyphPaint)
    case ColrGlyph(ColrGlyphPaint)
    case Transform(TransformPaint)
    case Translate(TranslatePaint)
    case Scale(ScalePaint)
    case Rotate(RotatePaint)
    case Skew(SkewPaint)
    case Composite(CompositePaint)


def pr_child(data: List[UInt8], base: Int, p: Int, off_pos: Int) raises -> PaintRef:
    var rel = rd_u24(data, p + off_pos)
    var abs_off = base + rel
    if abs_off < len(data):
        return PaintRef(abs_off)
    raise invalid_table(COLR_TAG)


def pr_parse_color_line(
    data: List[UInt8],
    base: Int,
    rel: Int,
    variable: Bool,
    vim: Optional[DeltaSetIndexMap],
    ivs: Optional[ItemVariationStore],
) raises -> ColorLine:
    var cl = base + rel
    if cl > len(data):
        raise invalid_table(COLR_TAG)
    var extend_raw = rd_u8(data, cl)
    var extend: Extend
    if extend_raw == 0:
        extend = Extend.Pad
    elif extend_raw == 1:
        extend = Extend.Repeat
    elif extend_raw == 2:
        extend = Extend.Reflect
    else:
        raise Error(ERR_UNSUPPORTED)
    var count = Int(rd_u16(data, cl + 1))
    var stride = 10 if variable else 6
    var stops_opt = slice_at(data, cl + 3, count * stride)
    if not stops_opt:
        raise invalid_table(COLR_TAG)
    return ColorLine(extend, stops_opt.value().copy(), count, variable, vim.copy(), ivs.copy())


def decode_paint(
    data: List[UInt8],
    vim: Optional[DeltaSetIndexMap],
    ivs: Optional[ItemVariationStore],
    paint: PaintRef,
    coords: List[Int16],
) raises -> Paint:
    """Decodes the `Paint` node at `paint` (absolute offset in `data`) at normalized `coords`."""
    var base = paint.offset
    if base > len(data):
        raise invalid_table(COLR_TAG)
    var p = base
    var fmt = rd_u8(data, p)
    if fmt == 1:
        var num_layers = rd_u8(data, p + 1)
        var first = rd_u32(data, p + 2)
        return Paint.ColrLayers(ColrLayersPaint(first, num_layers))
    if fmt == 2 or fmt == 3:
        var b = pr_vb(data, p, 5, fmt == 3)
        var palette = rd_u16(data, p + 1)
        var alpha = rd_f2(data, p + 3) + pr_dv(vim, ivs, b, 0, F2DOT14_SCALE, coords)
        return Paint.Solid(SolidPaint(palette, alpha))
    if fmt == 4 or fmt == 5:
        var is_var = fmt == 5
        var color_line = pr_parse_color_line(data, base, rd_u24(data, p + 1), is_var, vim, ivs)
        var b = pr_vb(data, p, 16, is_var)
        return Paint.LinearGradient(
            LinearPaint(
                color_line^,
                rd_i16f(data, p + 4) + pr_dv(vim, ivs, b, 0, 1.0, coords),
                rd_i16f(data, p + 6) + pr_dv(vim, ivs, b, 1, 1.0, coords),
                rd_i16f(data, p + 8) + pr_dv(vim, ivs, b, 2, 1.0, coords),
                rd_i16f(data, p + 10) + pr_dv(vim, ivs, b, 3, 1.0, coords),
                rd_i16f(data, p + 12) + pr_dv(vim, ivs, b, 4, 1.0, coords),
                rd_i16f(data, p + 14) + pr_dv(vim, ivs, b, 5, 1.0, coords),
            )
        )
    if fmt == 6 or fmt == 7:
        var is_var = fmt == 7
        var color_line = pr_parse_color_line(data, base, rd_u24(data, p + 1), is_var, vim, ivs)
        var b = pr_vb(data, p, 16, is_var)
        return Paint.RadialGradient(
            RadialPaint(
                color_line^,
                rd_i16f(data, p + 4) + pr_dv(vim, ivs, b, 0, 1.0, coords),
                rd_i16f(data, p + 6) + pr_dv(vim, ivs, b, 1, 1.0, coords),
                rd_u16f(data, p + 8) + pr_dv(vim, ivs, b, 2, 1.0, coords),
                rd_i16f(data, p + 10) + pr_dv(vim, ivs, b, 3, 1.0, coords),
                rd_i16f(data, p + 12) + pr_dv(vim, ivs, b, 4, 1.0, coords),
                rd_u16f(data, p + 14) + pr_dv(vim, ivs, b, 5, 1.0, coords),
            )
        )
    if fmt == 8 or fmt == 9:
        var is_var = fmt == 9
        var color_line = pr_parse_color_line(data, base, rd_u24(data, p + 1), is_var, vim, ivs)
        var b = pr_vb(data, p, 12, is_var)
        return Paint.SweepGradient(
            SweepPaint(
                color_line^,
                rd_i16f(data, p + 4) + pr_dv(vim, ivs, b, 0, 1.0, coords),
                rd_i16f(data, p + 6) + pr_dv(vim, ivs, b, 1, 1.0, coords),
                rd_f2(data, p + 8) + pr_dv(vim, ivs, b, 2, F2DOT14_SCALE, coords),
                rd_f2(data, p + 10) + pr_dv(vim, ivs, b, 3, F2DOT14_SCALE, coords),
            )
        )
    if fmt == 10:
        var child = pr_child(data, base, p, 1)
        return Paint.Glyph(GlyphPaint(child, rd_u16(data, p + 4)))
    if fmt == 11:
        return Paint.ColrGlyph(ColrGlyphPaint(rd_u16(data, p + 1)))
    if fmt == 12 or fmt == 13:
        var t = base + rd_u24(data, p + 4)
        if t > len(data):
            raise invalid_table(COLR_TAG)
        var tb: Optional[UInt32] = None
        if fmt == 13:
            tb = Optional[UInt32](rd_u32(data, t + 24))
        var child = pr_child(data, base, p, 1)
        var affine = Affine2D(
            rd_fixed(data, t) + pr_dv(vim, ivs, tb, 0, FIXED_SCALE, coords),
            rd_fixed(data, t + 4) + pr_dv(vim, ivs, tb, 1, FIXED_SCALE, coords),
            rd_fixed(data, t + 8) + pr_dv(vim, ivs, tb, 2, FIXED_SCALE, coords),
            rd_fixed(data, t + 12) + pr_dv(vim, ivs, tb, 3, FIXED_SCALE, coords),
            rd_fixed(data, t + 16) + pr_dv(vim, ivs, tb, 4, FIXED_SCALE, coords),
            rd_fixed(data, t + 20) + pr_dv(vim, ivs, tb, 5, FIXED_SCALE, coords),
        )
        return Paint.Transform(TransformPaint(child, affine))
    if fmt == 14 or fmt == 15:
        var b = pr_vb(data, p, 8, fmt == 15)
        var child = pr_child(data, base, p, 1)
        return Paint.Translate(
            TranslatePaint(
                child,
                rd_i16f(data, p + 4) + pr_dv(vim, ivs, b, 0, 1.0, coords),
                rd_i16f(data, p + 6) + pr_dv(vim, ivs, b, 1, 1.0, coords),
            )
        )
    if fmt >= 16 and fmt <= 23:
        var is_var = fmt % 2 == 1
        var uniform = fmt >= 20
        var centered = fmt == 18 or fmt == 19 or fmt == 22 or fmt == 23
        var sx: Float32
        var sy: Float32
        var cx: Float32 = 0.0
        var cy: Float32 = 0.0
        if not uniform and not centered:
            var b = pr_vb(data, p, 8, is_var)
            sx = rd_f2(data, p + 4) + pr_dv(vim, ivs, b, 0, F2DOT14_SCALE, coords)
            sy = rd_f2(data, p + 6) + pr_dv(vim, ivs, b, 1, F2DOT14_SCALE, coords)
        elif not uniform and centered:
            var b = pr_vb(data, p, 12, is_var)
            sx = rd_f2(data, p + 4) + pr_dv(vim, ivs, b, 0, F2DOT14_SCALE, coords)
            sy = rd_f2(data, p + 6) + pr_dv(vim, ivs, b, 1, F2DOT14_SCALE, coords)
            cx = rd_i16f(data, p + 8) + pr_dv(vim, ivs, b, 2, 1.0, coords)
            cy = rd_i16f(data, p + 10) + pr_dv(vim, ivs, b, 3, 1.0, coords)
        elif uniform and not centered:
            var b = pr_vb(data, p, 6, is_var)
            sx = rd_f2(data, p + 4) + pr_dv(vim, ivs, b, 0, F2DOT14_SCALE, coords)
            sy = sx
        else:
            var b = pr_vb(data, p, 10, is_var)
            sx = rd_f2(data, p + 4) + pr_dv(vim, ivs, b, 0, F2DOT14_SCALE, coords)
            sy = sx
            cx = rd_i16f(data, p + 6) + pr_dv(vim, ivs, b, 1, 1.0, coords)
            cy = rd_i16f(data, p + 8) + pr_dv(vim, ivs, b, 2, 1.0, coords)
        var child = pr_child(data, base, p, 1)
        return Paint.Scale(ScalePaint(child, sx, sy, cx, cy))
    if fmt >= 24 and fmt <= 27:
        var is_var = fmt % 2 == 1
        var centered = fmt >= 26
        var b = pr_vb(data, p, 10 if centered else 6, is_var)
        var angle = rd_f2(data, p + 4) + pr_dv(vim, ivs, b, 0, F2DOT14_SCALE, coords)
        var cx: Float32 = 0.0
        var cy: Float32 = 0.0
        if centered:
            cx = rd_i16f(data, p + 6) + pr_dv(vim, ivs, b, 1, 1.0, coords)
            cy = rd_i16f(data, p + 8) + pr_dv(vim, ivs, b, 2, 1.0, coords)
        var child = pr_child(data, base, p, 1)
        return Paint.Rotate(RotatePaint(child, angle, cx, cy))
    if fmt >= 28 and fmt <= 31:
        var is_var = fmt % 2 == 1
        var centered = fmt >= 30
        var b = pr_vb(data, p, 12 if centered else 8, is_var)
        var x_skew = rd_f2(data, p + 4) + pr_dv(vim, ivs, b, 0, F2DOT14_SCALE, coords)
        var y_skew = rd_f2(data, p + 6) + pr_dv(vim, ivs, b, 1, F2DOT14_SCALE, coords)
        var cx: Float32 = 0.0
        var cy: Float32 = 0.0
        if centered:
            cx = rd_i16f(data, p + 8) + pr_dv(vim, ivs, b, 2, 1.0, coords)
            cy = rd_i16f(data, p + 10) + pr_dv(vim, ivs, b, 3, 1.0, coords)
        var child = pr_child(data, base, p, 1)
        return Paint.Skew(SkewPaint(child, x_skew, y_skew, cx, cy))
    if fmt == 32:
        var source = pr_child(data, base, p, 1)
        var mode_opt = composite_mode_from_u8(rd_u8(data, p + 4))
        if not mode_opt:
            raise Error(ERR_UNSUPPORTED)
        var backdrop = pr_child(data, base, p, 5)
        return Paint.Composite(CompositePaint(source, mode_opt.value(), backdrop))
    raise Error(ERR_UNSUPPORTED)
