# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/instance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The per-instance GPU ABI: 128 bytes, eight vec4 fields, device pixels.

Deviations from upstream: `with_spatial_id` and the spatial-tag
codecs are here (they need `Kind`) but `SpatialNode` is not ported.
"""
from std.math import isfinite, floor
from std.memory import bitcast
from rune_paint.pack import pack_clip_radii
from rune_paint.homography import Mat9f, m9f
from rune_paint.types import V4, U4, round_away, sanitize_unit_opacity
from rune_core.color import Color
from rune_core.blend_mode import Blend, BlendMode
from rune_motion.oklab import srgb_encode
from rune_paint.layer import ClipCurve, LayerFilter, LayerSpec, encode_signed_clip_radius, layer_blur_sigma
import rune_paint.shader_consts as sc

comptime NO_CLIP = V4(-1e6, -1e6, 1e6, 1e6)
comptime INSTANCE_WORDS: Int = 32

comptime KIND_RECT: Float32 = 0.0
comptime KIND_SHADOW: Float32 = 1.0
comptime KIND_GLYPH: Float32 = 2.0
comptime KIND_INSET: Float32 = 3.0
comptime KIND_GRADIENT: Float32 = 4.0
comptime KIND_SEGMENT: Float32 = 5.0
comptime KIND_TRIANGLE: Float32 = 6.0
comptime KIND_IMAGE: Float32 = 7.0
comptime KIND_LAYER: Float32 = 8.0
comptime KIND_LAYER_END: Float32 = 9.0
comptime KIND_DASHED: Float32 = 10.0
comptime KIND_RADIAL: Float32 = 11.0
comptime KIND_EFFECT: Float32 = 12.0
comptime KIND_BACKDROP_BLUR: Float32 = 13.0

comptime LAYER_FADE_STOPS_PARAM: Float32 = 9.0
comptime LAYER_AFFINE_PARAM: Float32 = 3.0
comptime LAYER_PERSPECTIVE_PARAM: Float32 = 5.0

comptime SPATIAL_PARAMS_MASK: UInt32 = 0xFFF00000
comptime SPATIAL_PARAMS_TAG: UInt32 = 0x4B200000
comptime SPATIAL_ID_PAYLOAD_MASK: UInt32 = 0x000FFFF0

comptime LAYER_BLEND_MODE_MASK: UInt32 = 0x7F
comptime LAYER_ISOLATE_BIT: UInt32 = 1 << 8
comptime LAYER_FILTER_SHIFT: UInt32 = 9
comptime LAYER_FILTER_MASK: UInt32 = 0x3
comptime LAYER_MIPS_BIT: UInt32 = 1 << 11
comptime EFFECT_FALLBACK_TAG: UInt32 = 0x00A50000
comptime EFFECT_FALLBACK_MASK: UInt32 = 0x00FF0000

# Word indices into the instance viewed as `[u32; 32]` (`word::*`).
comptime WORD_RECT: Int = 0
comptime WORD_RADII: Int = 4
comptime WORD_FILL: Int = 8
comptime WORD_BORDER: Int = 12
comptime WORD_PARAMS: Int = 16
comptime WORD_PARAMS_W: Int = 19
comptime WORD_UV: Int = 20
comptime WORD_CLIP: Int = 24
comptime WORD_FADE: Int = 28


@fieldwise_init
struct OpacityFields(Copyable, ImplicitlyCopyable):
    """Which fields of an instance carry colour or opacity."""
    var fill: Bool
    var border: Bool
    var uv: Bool
    var params_w: Bool


enum Kind(Copyable, ImplicitlyCopyable, Equatable):
    case Rect
    case Shadow
    case Glyph
    case Inset
    case Gradient
    case Segment
    case Triangle
    case Image
    case Layer
    case LayerEnd
    case Dashed
    case Radial
    case Effect
    case BackdropBlur

    comptime COUNT: Int = 14

    def as_u8(self) -> UInt8:
        match self:
            case Kind.Rect:
                return 0
            case Kind.Shadow:
                return 1
            case Kind.Glyph:
                return 2
            case Kind.Inset:
                return 3
            case Kind.Gradient:
                return 4
            case Kind.Segment:
                return 5
            case Kind.Triangle:
                return 6
            case Kind.Image:
                return 7
            case Kind.Layer:
                return 8
            case Kind.LayerEnd:
                return 9
            case Kind.Dashed:
                return 10
            case Kind.Radial:
                return 11
            case Kind.Effect:
                return 12
            case Kind.BackdropBlur:
                return 13

    def as_u32(self) -> UInt32:
        return UInt32(self.as_u8())

    def as_f32(self) -> Float32:
        return Float32(self.as_u8())

    def opacity_fields(self) -> OpacityFields:
        match self:
            case Kind.Rect:
                return OpacityFields(True, True, False, True)
            case Kind.Gradient:
                return OpacityFields(True, True, True, True)
            case Kind.Dashed:
                return OpacityFields(True, True, False, False)
            case Kind.Radial:
                return OpacityFields(True, True, False, False)
            case Kind.Shadow:
                return OpacityFields(True, False, False, False)
            case Kind.Glyph:
                return OpacityFields(True, False, False, False)
            case Kind.Inset:
                return OpacityFields(True, False, False, False)
            case Kind.Segment:
                return OpacityFields(True, False, False, False)
            case Kind.Triangle:
                return OpacityFields(True, False, False, False)
            case Kind.Image:
                return OpacityFields(True, False, False, False)
            case Kind.Layer:
                return OpacityFields(True, False, False, False)
            case Kind.BackdropBlur:
                return OpacityFields(True, False, False, False)
            case Kind.LayerEnd:
                return OpacityFields(False, False, False, False)
            case Kind.Effect:
                return OpacityFields(False, False, False, False)

    @staticmethod
    def from_u8(v: UInt8) -> Optional[Kind]:
        if v == 0:
            return Kind.Rect
        if v == 1:
            return Kind.Shadow
        if v == 2:
            return Kind.Glyph
        if v == 3:
            return Kind.Inset
        if v == 4:
            return Kind.Gradient
        if v == 5:
            return Kind.Segment
        if v == 6:
            return Kind.Triangle
        if v == 7:
            return Kind.Image
        if v == 8:
            return Kind.Layer
        if v == 9:
            return Kind.LayerEnd
        if v == 10:
            return Kind.Dashed
        if v == 11:
            return Kind.Radial
        if v == 12:
            return Kind.Effect
        if v == 13:
            return Kind.BackdropBlur
        return None

    @staticmethod
    def from_f32(v: Float32) -> Optional[Kind]:
        """Decodes `Instance.params[1]`: +-0.0 is Rect, exact integers 1..=13 their kind, and a
        spatial-tagged pattern its embedded kind; everything else is `None`."""
        var bits = bitcast[DType.uint32](v)
        if (bits << 1) == 0:
            return Kind.Rect
        if v >= 1.0 and v <= 13.0 and v == floor(v):
            return Kind.from_u8(UInt8(Int(v)))
        return unpack_tagged_kind(bits)


def unpack_tagged_kind(bits: UInt32) -> Optional[Kind]:
    if (bits & SPATIAL_PARAMS_MASK) == SPATIAL_PARAMS_TAG and (bits & SPATIAL_ID_PAYLOAD_MASK) != 0:
        return Kind.from_u8(UInt8(bits & 0xF))
    return None


def pack_kind_spatial(kind: Kind, spatial_id: UInt16) -> Float32:
    if spatial_id == 0:
        return kind.as_f32()
    return bitcast[DType.float32](SPATIAL_PARAMS_TAG | (UInt32(spatial_id) << 4) | kind.as_u32())


def unpack_spatial_id(v: Float32) -> UInt16:
    var bits = bitcast[DType.uint32](v)
    if unpack_tagged_kind(bits).__bool__():
        return UInt16((bits >> 4) & 0xFFFF)
    return 0


def unpack_kind_spatial(v: Float32) -> Tuple[Optional[Kind], UInt16]:
    return (Kind.from_f32(v), unpack_spatial_id(v))


@fieldwise_init
struct Globals(Copyable, ImplicitlyCopyable):
    """Uniform block (32 bytes): viewport, padding, `[srgb_blend, byte_source, 0, 0]` flags."""
    var viewport: SIMD[DType.float32, 2]
    var pad: SIMD[DType.float32, 2]
    var flags: V4


def _f32_to_u32_sat(v: Float32) -> UInt32:
    """Rust `f32 as u32`: saturating, NaN is 0."""
    if v != v or v <= 0.0:
        return 0
    if v >= 4294967040.0:
        return 0xFFFFFFFF
    return UInt32(v)


def color_to_srgb_u8(c: Color) -> SIMD[DType.uint8, 4]:
    var out = SIMD[DType.uint8, 4](0)
    var ch = V4(c.r, c.g, c.b, 0.0)
    for k in range(3):
        var v = ch[k]
        if isfinite(v):
            out[k] = UInt8(Int(round_away(srgb_encode(min(max(v, Float32(0.0)), Float32(1.0))) * 255.0)))
    if isfinite(c.a):
        out[3] = UInt8(Int(round_away(min(max(c.a, Float32(0.0)), Float32(1.0)) * 255.0)))
    return out


@fieldwise_init
struct EffectFallback(Copyable, ImplicitlyCopyable):
    """`pack_effect_fallback` result: packed `fill[0..3]` and border width."""
    var packed: SIMD[DType.float32, 4]
    var border_width: Float32


@fieldwise_init
struct Instance(Copyable, ImplicitlyCopyable):
    """One instance, in device pixels (8 x vec4 = 128 bytes).

    `params = [border width, kind, shadow sigma, glyph coverage exponent]`.
    `fade`: see `pack.pack_fade`; `fade[3]` is the packed clip radii (`pack_clip_radii`).
    """
    var rect: V4
    var radii: V4
    var fill: V4
    var border: V4
    var params: V4
    var uv: V4
    var clip: V4
    var fade: U4

    @staticmethod
    def zeroed() -> Instance:
        return Instance(V4(0), V4(0), V4(0), V4(0), V4(0), V4(0), V4(0), U4(0))

    def kind(self) -> Optional[Kind]:
        return Kind.from_f32(self.params[1])

    def spatial_id(self) -> UInt16:
        return unpack_spatial_id(self.params[1])

    def with_spatial_id(self, spatial_id: UInt16) -> Instance:
        var out = self
        var k = self.kind()
        if k:
            out.params[1] = pack_kind_spatial(k.value(), spatial_id)
        return out

    def round_clip(mut self, radius: Float32, curve: ClipCurve):
        var r = encode_signed_clip_radius(radius, curve)
        self.round_clip_corners(V4(r))

    def round_clip_corners(mut self, radii: V4):
        self.fade[3] = pack_clip_radii(self.clip, radii)

    @staticmethod
    def begin_layer(bounds: V4, clip: V4, spec: LayerSpec) -> Instance:
        """Begin an isolated scope; `bounds` is a device-pixel `[x, y, w, h]`."""
        var inst = Instance.zeroed()
        inst.rect = bounds
        inst.clip = clip
        inst.fill = V4(0.0, 0.0, 0.0, sanitize_unit_opacity(spec.opacity))
        var add = sc.LAYER_ADDITIVE_PARAM if spec.blend == Blend.PlusLighter else Float32(0.0)
        inst.params = V4(add, KIND_LAYER, layer_blur_sigma(spec.blur), 0.0)
        inst.round_clip(spec.clip_radius, spec.clip_curve)
        return inst

    def turned(self, angle: Float32, pivot: SIMD[DType.float32, 2]) -> Instance:
        """Turn this scope's composite `angle` radians clockwise about `pivot`."""
        var s = self
        if s.is_perspective_layer():
            s.params[3] = 0.0
            s.uv[0] = 0.0
            s.uv[1] = 0.0
            s.fill[0] = 0.0
            s.fill[1] = 0.0
            s.fill[2] = 0.0
        elif s.is_affine_layer():
            s.params[3] = 0.0
            s.uv[0] = 0.0
            s.uv[1] = 0.0
        s.border = V4(0.0, angle, pivot[0], pivot[1])
        return s

    def affine(self, mat: Affine2x3) -> Instance:
        var s = self
        if s.kind() and s.kind().value() == Kind.Layer:
            if s.is_perspective_layer() or s.layer_fade_stops():
                s.fill[0] = 0.0
                s.fill[1] = 0.0
                s.fill[2] = 0.0
            s.params[3] = LAYER_AFFINE_PARAM
            s.border = V4(mat.m[0], mat.m[1], mat.m[2], mat.m[3])
            s.uv[0] = mat.m[4]
            s.uv[1] = mat.m[5]
        return s

    def perspective(self, h: Mat9f) -> Instance:
        """Transform this scope's composite by the 3x3 homography `h` (row-major, device pixels):
        `params[3] = 5`, `border = [h00, h01, h10, h11]`, `uv[0..2] = [h02, h12]`,
        `fill[0..3] = [h20, h21, h22]` (`fill[3]` kept for opacity)."""
        var s = self
        if s.kind() and s.kind().value() == Kind.Layer:
            s.params[3] = LAYER_PERSPECTIVE_PARAM
            s.border = V4(h[0], h[1], h[3], h[4])
            s.uv[0] = h[2]
            s.uv[1] = h[5]
            s.fill[0] = h[6]
            s.fill[1] = h[7]
            s.fill[2] = h[8]
        return s

    def perspective_matrix(self) -> Mat9f:
        """The homography packed by `perspective` (valid when `is_perspective_layer()`)."""
        return m9f(
            self.border[0], self.border[1], self.uv[0],
            self.border[2], self.border[3], self.uv[1],
            self.fill[0], self.fill[1], self.fill[2],
        )

    @staticmethod
    def end_layer() -> Instance:
        var inst = Instance.zeroed()
        inst.params = V4(0.0, KIND_LAYER_END, 0.0, 0.0)
        return inst

    def _is_layer(self) -> Bool:
        var k = self.kind()
        return Bool(k) and k.value() == Kind.Layer

    def is_affine_layer(self) -> Bool:
        return self._is_layer() and bitcast[DType.uint32](self.params[3]) == bitcast[DType.uint32](LAYER_AFFINE_PARAM)

    def is_perspective_layer(self) -> Bool:
        return self._is_layer() and bitcast[DType.uint32](self.params[3]) == bitcast[DType.uint32](LAYER_PERSPECTIVE_PARAM)

    def _layer_flags(self) -> Optional[UInt32]:
        var p = self.params[0]
        if self._is_layer() and isfinite(p) and p >= 0.0 and p <= 65535.0 and p == floor(p):
            return UInt32(p)
        return None

    def layer_blend(self) -> Blend:
        var f = self._layer_flags()
        if f and (f.value() & 1) != 0:
            return Blend.PlusLighter
        return Blend.SourceOver

    def layer_blend_mode(self) -> BlendMode:
        """The composite `BlendMode` (`params[0]` bits `1..=7`) of a `Kind::Layer` record."""
        var f = self._layer_flags()
        if f:
            var m = BlendMode.from_u8(UInt8((f.value() >> 1) & LAYER_BLEND_MODE_MASK))
            if m:
                return m.value()
        return BlendMode.Normal

    def with_blend_mode(self, mode: BlendMode) -> Instance:
        """Attaches a composite `BlendMode` to a `Kind::Layer` record, keeping the other flags."""
        var s = self
        if s._is_layer():
            var keep = (s._layer_flags().or_else(0)) & (UInt32(1) | LAYER_ISOLATE_BIT | (LAYER_FILTER_MASK << LAYER_FILTER_SHIFT) | LAYER_MIPS_BIT)
            s.params[0] = Float32(keep | (UInt32(mode.as_u8()) << 1))
        return s

    def layer_isolated(self) -> Bool:
        var f = self._layer_flags()
        return Bool(f) and (f.value() & LAYER_ISOLATE_BIT) != 0

    def with_isolated(self, isolated: Bool) -> Instance:
        var s = self
        if s._is_layer():
            var flags = s._layer_flags().or_else(0)
            var nxt = (flags | LAYER_ISOLATE_BIT) if isolated else (flags & ~LAYER_ISOLATE_BIT)
            s.params[0] = Float32(nxt)
        return s

    def isolated(self) -> Instance:
        return self.with_isolated(True)

    def layer_filter(self) -> LayerFilter:
        var f = self._layer_flags()
        if f:
            var parsed = LayerFilter.from_u8(UInt8((f.value() >> LAYER_FILTER_SHIFT) & LAYER_FILTER_MASK))
            if parsed:
                return parsed.value()
        return LayerFilter.Linear

    def with_layer_filter(self, filter: LayerFilter) -> Instance:
        var s = self
        if s._is_layer():
            var flags = s._layer_flags().or_else(0) & ~(LAYER_FILTER_MASK << LAYER_FILTER_SHIFT)
            s.params[0] = Float32(flags | (UInt32(filter.as_u8()) << LAYER_FILTER_SHIFT))
        return s

    def layer_mips(self) -> Bool:
        var f = self._layer_flags()
        return Bool(f) and (f.value() & LAYER_MIPS_BIT) != 0

    def with_layer_mips(self, mips: Bool) -> Instance:
        var s = self
        if s._is_layer():
            var flags = s._layer_flags().or_else(0)
            s.params[0] = Float32((flags | LAYER_MIPS_BIT) if mips else (flags & ~LAYER_MIPS_BIT))
        return s

    def with_fade_stops(self, stops: SIMD[DType.float32, 2]) -> Instance:
        var s = self
        if s._is_layer():
            if s.is_affine_layer() or s.is_perspective_layer():
                s.border = V4(0)
                s.uv[0] = 0.0
                s.uv[1] = 0.0
                s.fill[2] = 0.0
            s.params[3] = LAYER_FADE_STOPS_PARAM
            s.fill[0] = stops[0]
            s.fill[1] = stops[1]
        return s

    def layer_fade_stops(self) -> Optional[SIMD[DType.float32, 2]]:
        if self._is_layer() and bitcast[DType.uint32](self.params[3]) == bitcast[DType.uint32](LAYER_FADE_STOPS_PARAM):
            return SIMD[DType.float32, 2](self.fill[0], self.fill[1])
        return None

    def effect_mark(self) -> Optional[UInt32]:
        var k = self.kind()
        if not (Bool(k) and k.value() == Kind.Effect):
            return None
        return effect_mark(self)

    def effect_slant(self) -> Float32:
        var k = self.kind()
        if Bool(k) and k.value() == Kind.Effect:
            return self.border[2]
        return 0.0

    @staticmethod
    def pack_effect_fallback(fill: Color, border_width_px: Float32, border_color: Color) -> EffectFallback:
        var f = color_to_srgb_u8(fill)
        var bw = border_width_px if (isfinite(border_width_px) and border_width_px > 0.0) else Float32(0.0)
        var b = color_to_srgb_u8(border_color) if bw > 0.0 else SIMD[DType.uint8, 4](0)
        if not (b[3] > 0):
            bw = 0.0
        if f[3] == 0 and bw == 0.0:
            return EffectFallback(V4(0), 0.0)
        var fill_rgb = UInt32(f[0]) | (UInt32(f[1]) << 8) | (UInt32(f[2]) << 16)
        var border_rgb = UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16)
        var alphas = EFFECT_FALLBACK_TAG | UInt32(f[3]) | (UInt32(b[3]) << 8)
        return EffectFallback(V4(Float32(fill_rgb), Float32(border_rgb), Float32(alphas), 0.0), bw)

    def effect_fallback_rect(self) -> Optional[Instance]:
        """Rebuilds the `Kind::Rect` fallback of a `Kind::Effect` slot, or `None`."""
        var k = self.kind()
        if not (Bool(k) and k.value() == Kind.Effect):
            return None
        for i in range(4):
            if not isfinite(self.rect[i]):
                return None
        if self.rect[2] <= 0.0 or self.rect[3] <= 0.0:
            return None
        var tag_f = self.fill[2]
        if (not isfinite(tag_f)) or tag_f < Float32(EFFECT_FALLBACK_TAG) or tag_f > Float32(EFFECT_FALLBACK_TAG | 0xFFFF) or tag_f != floor(tag_f):
            return None
        var alphas = UInt32(tag_f)
        if (alphas & EFFECT_FALLBACK_MASK) != EFFECT_FALLBACK_TAG:
            return None
        if not isfinite(self.fill[3]):
            return None
        var opacity = sanitize_unit_opacity(self.fill[3])
        if opacity <= 0.0:
            return None
        var fa8 = alphas & 0xFF
        var ba8 = (alphas >> 8) & 0xFF
        var bw = self.border[3] if (isfinite(self.border[3]) and self.border[3] > 0.0 and ba8 > 0) else Float32(0.0)
        if fa8 == 0 and bw == 0.0:
            return None
        var fill = _decode_fallback(self.fill[0], fa8, opacity)
        var border = _decode_fallback(self.fill[1], ba8, opacity) if bw > 0.0 else V4(0)
        var slant = self.border[2]
        var uv = V4(0)
        if isfinite(slant) and slant != 0.0:
            var max_t = self.rect[2] / self.rect[3]
            if isfinite(max_t) and max_t >= 0.0:
                uv = V4(min(max(slant, -max_t), max_t), 0.0, 0.0, -1.0)
        return Instance(self.rect, self.radii, fill, border, V4(bw, KIND_RECT, 0.0, opacity), uv, self.clip, self.fade)

    def is_lcd_glyph(self) -> Bool:
        var k = self.kind()
        if not (Bool(k) and k.value() == Kind.Glyph):
            return False
        if self.radii[3] > 0.0:
            var mode = UInt32(self.border[3] + 0.5)
            return mode == sc.OUTLINE_MODE_RGB or mode == sc.OUTLINE_MODE_BGR
        var filtered = self.uv[2] > 0.0 or self.params[0] != 0.0
        return self.radii[0] > sc.FLAG_ON_THRESHOLD and not filtered

    def scale_opacity(mut self, opacity_in: Float32):
        """Scales only colour/opacity fields (flattening into an enclosing layer's opacity)."""
        var opacity = Float32(0.0)
        if isfinite(opacity_in) and opacity_in > 0.0:
            opacity = min(opacity_in, Float32(1.0))
        if opacity == 1.0:
            return
        var k = self.kind()
        if not k:
            return
        if self.is_affine_layer() or self.is_perspective_layer() or Bool(self.layer_fade_stops()):
            self.fill[3] = _scale_ch(self.fill[3], opacity)
            return
        var f = k.value().opacity_fields()
        if f.fill:
            self.fill = V4(_scale_ch(self.fill[0], opacity), _scale_ch(self.fill[1], opacity), _scale_ch(self.fill[2], opacity), _scale_ch(self.fill[3], opacity))
        if f.border:
            self.border = V4(_scale_ch(self.border[0], opacity), _scale_ch(self.border[1], opacity), _scale_ch(self.border[2], opacity), _scale_ch(self.border[3], opacity))
        if f.uv:
            self.uv = V4(_scale_ch(self.uv[0], opacity), _scale_ch(self.uv[1], opacity), _scale_ch(self.uv[2], opacity), _scale_ch(self.uv[3], opacity))
        if f.params_w:
            self.params[3] = _scale_ch(self.params[3], opacity)

    def words(self) -> SIMD[DType.uint32, 32]:
        """The instance as `[u32; 32]` (little-endian field order of the 128-byte ABI)."""
        var w = SIMD[DType.uint32, 32](0)
        var fields = [self.rect, self.radii, self.fill, self.border, self.params, self.uv, self.clip]
        for f in range(7):
            for k in range(4):
                w[f * 4 + k] = bitcast[DType.uint32](fields[f][k])
        for k in range(4):
            w[28 + k] = self.fade[k]
        return w


@fieldwise_init
struct Affine2x3(Copyable, ImplicitlyCopyable):
    """A row-major 2x3 affine `[a, b, c, d, tx, ty]`."""
    var m: SIMD[DType.float32, 8]


def _scale_ch(v: Float32, opacity: Float32) -> Float32:
    return 0.0 if opacity == 0.0 else v * opacity


def _decode_fallback(rgb_f: Float32, a8: UInt32, opacity: Float32) -> V4:
    if a8 == 0 or (not isfinite(rgb_f)) or rgb_f < 0.0:
        return V4(0)
    var rgb = UInt32(rgb_f) & 0x00FFFFFF
    var a = (Float32(a8) / 255.0) * opacity
    return V4(
        (Float32(rgb & 0xFF) / 255.0) * a,
        (Float32((rgb >> 8) & 0xFF) / 255.0) * a,
        (Float32((rgb >> 16) & 0xFF) / 255.0) * a,
        a,
    )


def effect_mark(i: Instance) -> UInt32:
    """An effect slot's `El::effect` tag from the two exact 16-bit floats in `border`."""
    return (_f32_to_u32_sat(i.border[0]) & 0xFFFF) | ((_f32_to_u32_sat(i.border[1]) & 0xFFFF) << 16)
