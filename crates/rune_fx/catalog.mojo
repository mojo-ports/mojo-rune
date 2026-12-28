# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/catalog.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# The fill catalog: each fill style's id, display name, params (with ranges and units) and named
# presets, plus generic get/set by param id and Rust emission. A tool can build its style list,
# inspector and code output from this instead of keeping its own schema.
#
# Param ids are the Rust field names, so `fill_to_rust` can write struct literals.
#
# GENERATED from catalog.rs, fill.rs (choices!), fill/styles.rs (params!) by a one-off script; the
# tables below are the Rust tables, transcribed. Deviations (Mojo 1.3 has no closures, no trait
# objects, no associated consts):
# - `ParamValue` (to_value / from_value / rust) is per-type functions: `_to_f32`, `_to_u32`, `_to_bool`,
#   `_to_rgb`, `_to_stops`, `_to_point`, `_to_points`, `_to_choice`, and `_rust_*` formatters.
# - `Preset.make` (a `fn() -> FillStyle` pointer) is `Preset.key` (the params-struct method name) and
#   `_make_style(style_index, key)`.
# - Methods on `FillParams` (`info`, `get`, `set`, `to_rust`) are free functions `fill_info`, `fill_get`,
#   `fill_set`, `fill_to_rust` (FillParams lives in fill/mod.mojo).
# - `Value` equality (`PartialEq`) is `value_eq`.
# - Float formatting: Rust `{:?}` is approximated by Mojo `String(Float32)` (same for the catalog's values).
#
# Choice ordering (`ALL`) is the enum's variant order, as in the Rust `choices!` macro.

from std.math import isfinite
from rune_fx.lib import PI32, Rgb
from rune_fx.fill.mod import (
    FillAnchor,
    FillInput,
    FillParams,
    FillStyle,
    DitherPattern,
    GradientKind,
    Stops,
)
from rune_fx.fill.styles import (
    DitherParams,
    FlutedGlassParams,
    GrainGradientParams,
    HalftoneParams,
    LiquidMetalParams,
    MeshGradientParams,
    MetaballParams,
    PlasticParams,
    SwirlParams,
    VoronoiParams,
    WaveParams,
)

comptime F2 = SIMD[DType.float32, 2]


enum Unit(Copyable, ImplicitlyCopyable, Equatable):
    """How a number reads in an inspector."""

    case NONE
    # Points.
    case PT
    # Radians (show as degrees).
    case RADIANS
    # 0..1 of something (show as a percentage).
    case FRACTION
    # Per second (speeds, rates).
    case PER_SECOND


@fieldwise_init
struct Choice(Copyable, ImplicitlyCopyable, Equatable):
    """One option of a choice param."""

    var id: String
    var name: String
    var rust: String


union ParamKind(Copyable):
    """A tunable param's kind."""

    # A float; `step` is a sensible slider step.
    case Number(Float32, Float32, Float32, Unit)
    # A whole number.
    case Count(UInt32, UInt32)
    case Toggle()
    case ChoiceList(List[Choice])
    case Color()
    # An ordered colour list (`Stops`).
    case Colors(Int, Int)
    # A point in the shape's rect, 0..1 on each axis.
    case Point()
    # Up to `max` points in the shape's rect (one per colour of a `Colors` param).
    case Points(Int)


@fieldwise_init
struct Param(Copyable):
    """A tunable param. Its default is whatever the style's `Default` (or a preset) holds."""

    var id: String
    var name: String
    var kind: ParamKind


union Value(Copyable):
    """A param's value."""

    case Number(Float32)
    case Count(UInt32)
    case Toggle(Bool)
    # Index into the param's `Choice` list.
    case Choice(Int)
    case Color(Rgb)
    case Colors(Stops)
    case Point(F2)
    case Points(List[F2])


@fieldwise_init
struct Preset(Copyable):
    """A named starting point for a style."""

    var id: String
    var name: String
    # The Rust expression that builds it, for emitted code.
    var rust: String
    # Index of the style in `fill_styles()`.
    var style_index: Int
    # The params-struct constructor's name (Rust `make`).
    var key: String

    def style(self) -> FillStyle:
        return _make_style(self.style_index, self.key)

    def fill(self) -> FillParams:
        return FillParams.new(self.style())


@fieldwise_init
struct StyleInfo(Copyable):
    """A fill style as a catalog entry."""

    # Stable id, snake_case ("liquid_metal").
    var id: String
    var name: String
    var summary: String
    # The params type, for emitted code.
    var rust: String
    # The style's own params, in inspector order. `FILL_COMMON` applies to every style.
    var params: List[Param]
    # Named presets; the first is the style's `Default`.
    var presets: List[Preset]
    # Whether the style may read the backdrop (always for glass; for some inputs otherwise).
    var reads_backdrop: Bool

    def preset(self, id: String) -> Optional[Preset]:
        for p in self.presets:
            if p.id == id:
                return Optional[Preset](p)
        return Optional[Preset]()

    def default_fill(self) -> FillParams:
        """The style with its default params."""
        return self.presets[0].fill()


def fill_common() -> List[Param]:
    """Params every fill style has (`FillParams::COMMON`)."""
    var out = List[Param]()
    out.append(Param("border", "Border", ParamKind.Number(0.0, 32.0, 0.5, Unit.PT)))
    out.append(Param("intensity", "Intensity", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    return out^



def fill_input_choices() -> List[Choice]:
    """`FillInput::CHOICES`."""
    var out = List[Choice]()
    out.append(Choice("linear", "Linear", "FillInput::Linear"))
    out.append(Choice("radial", "Radial", "FillInput::Radial"))
    out.append(Choice("noise", "Noise", "FillInput::Noise"))
    out.append(Choice("backdrop", "Backdrop", "FillInput::Backdrop"))
    out.append(Choice("image", "Image", "FillInput::Image"))
    return out^


def _fill_input_index(v: FillInput) -> Int:
    """Position of `v` in `ALL` (the choices order)."""
    if v == FillInput.Linear:
        return 0
    if v == FillInput.Radial:
        return 1
    if v == FillInput.Noise:
        return 2
    if v == FillInput.Backdrop:
        return 3
    if v == FillInput.Image:
        return 4
    return 0


def _fill_input_from(i: Int) -> Optional[FillInput]:
    """`ALL.get(i)`."""
    if i == 0:
        return Optional[FillInput](FillInput.Linear)
    if i == 1:
        return Optional[FillInput](FillInput.Radial)
    if i == 2:
        return Optional[FillInput](FillInput.Noise)
    if i == 3:
        return Optional[FillInput](FillInput.Backdrop)
    if i == 4:
        return Optional[FillInput](FillInput.Image)
    return Optional[FillInput]()



def dither_pattern_choices() -> List[Choice]:
    """`DitherPattern::CHOICES`."""
    var out = List[Choice]()
    out.append(Choice("bayer2", "Bayer 2×2", "DitherPattern::Bayer2"))
    out.append(Choice("bayer4", "Bayer 4×4", "DitherPattern::Bayer4"))
    out.append(Choice("bayer8", "Bayer 8×8", "DitherPattern::Bayer8"))
    out.append(Choice("blue_noise", "Blue noise", "DitherPattern::BlueNoise"))
    out.append(Choice("white", "White noise", "DitherPattern::White"))
    return out^


def _dither_pattern_index(v: DitherPattern) -> Int:
    """Position of `v` in `ALL` (the choices order)."""
    if v == DitherPattern.Bayer2:
        return 0
    if v == DitherPattern.Bayer4:
        return 1
    if v == DitherPattern.Bayer8:
        return 2
    if v == DitherPattern.BlueNoise:
        return 3
    if v == DitherPattern.White:
        return 4
    return 0


def _dither_pattern_from(i: Int) -> Optional[DitherPattern]:
    """`ALL.get(i)`."""
    if i == 0:
        return Optional[DitherPattern](DitherPattern.Bayer2)
    if i == 1:
        return Optional[DitherPattern](DitherPattern.Bayer4)
    if i == 2:
        return Optional[DitherPattern](DitherPattern.Bayer8)
    if i == 3:
        return Optional[DitherPattern](DitherPattern.BlueNoise)
    if i == 4:
        return Optional[DitherPattern](DitherPattern.White)
    return Optional[DitherPattern]()



def gradient_kind_choices() -> List[Choice]:
    """`GradientKind::CHOICES`."""
    var out = List[Choice]()
    out.append(Choice("linear", "Linear", "GradientKind::Linear"))
    out.append(Choice("radial", "Radial", "GradientKind::Radial"))
    out.append(Choice("conic", "Conic", "GradientKind::Conic"))
    return out^


def _gradient_kind_index(v: GradientKind) -> Int:
    """Position of `v` in `ALL` (the choices order)."""
    if v == GradientKind.Linear:
        return 0
    if v == GradientKind.Radial:
        return 1
    if v == GradientKind.Conic:
        return 2
    return 0


def _gradient_kind_from(i: Int) -> Optional[GradientKind]:
    """`ALL.get(i)`."""
    if i == 0:
        return Optional[GradientKind](GradientKind.Linear)
    if i == 1:
        return Optional[GradientKind](GradientKind.Radial)
    if i == 2:
        return Optional[GradientKind](GradientKind.Conic)
    return Optional[GradientKind]()



def fill_anchor_choices() -> List[Choice]:
    """`FillAnchor::CHOICES`."""
    var out = List[Choice]()
    out.append(Choice("world", "World", "FillAnchor::World"))
    out.append(Choice("element", "Element", "FillAnchor::Element"))
    return out^


def _fill_anchor_index(v: FillAnchor) -> Int:
    """Position of `v` in `ALL` (the choices order)."""
    if v == FillAnchor.World:
        return 0
    if v == FillAnchor.Element:
        return 1
    return 0


def _fill_anchor_from(i: Int) -> Optional[FillAnchor]:
    """`ALL.get(i)`."""
    if i == 0:
        return Optional[FillAnchor](FillAnchor.World)
    if i == 1:
        return Optional[FillAnchor](FillAnchor.Element)
    return Optional[FillAnchor]()


# ---------------------------------------------------------------- Value conversions (ParamValue)


def value_eq(a: Value, b: Value) -> Bool:
    """`PartialEq` for `Value` (f32 compares by `==`, so NaN is unequal to itself)."""
    match a:
        case Value.Number(x):
            match b:
                case Value.Number(y):
                    return x == y
                case _:
                    return False
        case Value.Count(x):
            match b:
                case Value.Count(y):
                    return x == y
                case _:
                    return False
        case Value.Toggle(x):
            match b:
                case Value.Toggle(y):
                    return x == y
                case _:
                    return False
        case Value.Choice(x):
            match b:
                case Value.Choice(y):
                    return x == y
                case _:
                    return False
        case Value.Color(x):
            match b:
                case Value.Color(y):
                    return x.r == y.r and x.g == y.g and x.b == y.b
                case _:
                    return False
        case Value.Colors(x):
            match b:
                case Value.Colors(y):
                    if len(x.c) != len(y.c):
                        return False
                    for k in range(len(x.c)):
                        if not (x.c[k].r == y.c[k].r and x.c[k].g == y.c[k].g and x.c[k].b == y.c[k].b):
                            return False
                    return True
                case _:
                    return False
        case Value.Point(x):
            match b:
                case Value.Point(y):
                    return x[0] == y[0] and x[1] == y[1]
                case _:
                    return False
        case Value.Points(x):
            match b:
                case Value.Points(y):
                    if len(x) != len(y):
                        return False
                    for k in range(len(x)):
                        if not (x[k][0] == y[k][0] and x[k][1] == y[k][1]):
                            return False
                    return True
                case _:
                    return False


def _opt_value_eq(a: Optional[Value], b: Optional[Value]) -> Bool:
    if not a.__bool__():
        return not b.__bool__()
    if not b.__bool__():
        return False
    return value_eq(a.value(), b.value())


def _to_f32(v: Value) -> Optional[Float32]:
    """`f32::from_value`: a finite number, or a count."""
    match v:
        case Value.Number(x):
            if isfinite(x):
                return Optional[Float32](x)
            return Optional[Float32]()
        case Value.Count(n):
            return Optional[Float32](Float32(n))
        case _:
            return Optional[Float32]()


def _to_u32(v: Value) -> Optional[UInt32]:
    """`u32::from_value`: a count, or a finite number rounded and clamped at 0."""
    match v:
        case Value.Count(n):
            return Optional[UInt32](n)
        case Value.Number(x):
            if isfinite(x):
                var r = max(round(x), 0.0)
                return Optional[UInt32](UInt32(r))
            return Optional[UInt32]()
        case _:
            return Optional[UInt32]()


def _to_bool(v: Value) -> Optional[Bool]:
    match v:
        case Value.Toggle(b):
            return Optional[Bool](b)
        case _:
            return Optional[Bool]()


def _to_rgb(v: Value) -> Optional[Rgb]:
    match v:
        case Value.Color(c):
            return Optional[Rgb](c)
        case _:
            return Optional[Rgb]()


def _to_stops(v: Value) -> Optional[Stops]:
    match v:
        case Value.Colors(s):
            return Optional[Stops](s.copy())
        case _:
            return Optional[Stops]()


def _to_point(v: Value) -> Optional[F2]:
    match v:
        case Value.Point(p):
            if isfinite(p[0]) and isfinite(p[1]):
                return Optional[F2](p)
            return Optional[F2]()
        case _:
            return Optional[F2]()


def _to_points(v: Value) -> Optional[List[F2]]:
    match v:
        case Value.Points(p):
            for k in range(len(p)):
                if not (isfinite(p[k][0]) and isfinite(p[k][1])):
                    return Optional[List[F2]]()
            return Optional[List[F2]](p.copy())
        case _:
            return Optional[List[F2]]()


def _to_choice(v: Value, n: Int) -> Optional[Int]:
    """A choice index, when it is in range (`ALL.get(i)`)."""
    match v:
        case Value.Choice(i):
            if i >= 0 and i < n:
                return Optional[Int](i)
            return Optional[Int]()
        case _:
            return Optional[Int]()


def _rust_f32(v: Float32) -> String:
    """`write_float`: a non-finite value writes as 0."""
    var x = v if isfinite(v) else Float32(0.0)
    return String(x)


def _hex6(n: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String("")
    var x = n
    for _ in range(6):
        var d = Int(x & 0xF)
        var piece = String(digits[byte=d : d + 1])
        var prev = out.copy()
        out = piece + prev
        x = x >> 4
    return out


def _rust_rgb(c: Rgb) -> String:
    """`Rgb::rust`: `rgb(0xRRGGBB)`."""
    return "rgb(0x" + _hex6(c.hex()) + ")"


def _rust_stops(s: Stops) -> String:
    """`Stops::rust`: `Stops::hex(&[0x..., ...])`."""
    var out = String("Stops::hex(&[")
    var cs = s.as_slice()
    for k in range(len(cs)):
        if k > 0:
            out += ", "
        out += "0x" + _hex6(cs[k].hex())
    return out + "])"


def _rust_point(p: F2) -> String:
    return "[" + _rust_f32(p[0]) + ", " + _rust_f32(p[1]) + "]"


def _rust_points(p: List[F2]) -> String:
    var out = String("[")
    for k in range(len(p)):
        if k > 0:
            out += ", "
        out += _rust_point(p[k])
    return out + "]"


def _rust_bool(b: Bool) -> String:
    if b:
        return "true"
    return "false"



def liquid_metal_params() -> List[Param]:
    """`LiquidMetalParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("tint", "Tint", ParamKind.Color()))
    out.append(Param("light", "Light", ParamKind.Color()))
    out.append(Param("flow", "Flow", ParamKind.Number(0.0, 1.5, 0.01, Unit.NONE)))
    out.append(Param("scale", "Scale", ParamKind.Number(16.0, 480.0, 1.0, Unit.PT)))
    out.append(Param("speed", "Speed", ParamKind.Number(0.0, 2.0, 0.01, Unit.PER_SECOND)))
    out.append(Param("bevel", "Bevel", ParamKind.Number(0.0, 48.0, 0.5, Unit.PT)))
    out.append(Param("dome", "Dome", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    out.append(Param("angle", "Angle", ParamKind.Number(-PI32, PI32, 0.01, Unit.RADIANS)))
    out.append(Param("iridescence", "Iridescence", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    out.append(Param("contrast", "Contrast", ParamKind.Number(0.5, 2.0, 0.01, Unit.NONE)))
    out.append(Param("anchor", "Anchor", ParamKind.ChoiceList(fill_anchor_choices())))
    return out^


def _liquid_metal_get(p: LiquidMetalParams, id: String) -> Optional[Value]:
    if id == "tint":
        return Optional[Value](Value.Color(p.tint))
    if id == "light":
        return Optional[Value](Value.Color(p.light))
    if id == "flow":
        return Optional[Value](Value.Number(p.flow))
    if id == "scale":
        return Optional[Value](Value.Number(p.scale))
    if id == "speed":
        return Optional[Value](Value.Number(p.speed))
    if id == "bevel":
        return Optional[Value](Value.Number(p.bevel))
    if id == "dome":
        return Optional[Value](Value.Number(p.dome))
    if id == "angle":
        return Optional[Value](Value.Number(p.angle))
    if id == "iridescence":
        return Optional[Value](Value.Number(p.iridescence))
    if id == "contrast":
        return Optional[Value](Value.Number(p.contrast))
    if id == "anchor":
        return Optional[Value](Value.Choice(_fill_anchor_index(p.anchor)))
    return Optional[Value]()


def _liquid_metal_set(mut p: LiquidMetalParams, id: String, v: Value) -> Bool:
    if id == "tint":
        var x = _to_rgb(v)
        if x.__bool__():
            p.tint = x.value()
            return True
        return False
    if id == "light":
        var x = _to_rgb(v)
        if x.__bool__():
            p.light = x.value()
            return True
        return False
    if id == "flow":
        var x = _to_f32(v)
        if x.__bool__():
            p.flow = x.value()
            return True
        return False
    if id == "scale":
        var x = _to_f32(v)
        if x.__bool__():
            p.scale = x.value()
            return True
        return False
    if id == "speed":
        var x = _to_f32(v)
        if x.__bool__():
            p.speed = x.value()
            return True
        return False
    if id == "bevel":
        var x = _to_f32(v)
        if x.__bool__():
            p.bevel = x.value()
            return True
        return False
    if id == "dome":
        var x = _to_f32(v)
        if x.__bool__():
            p.dome = x.value()
            return True
        return False
    if id == "angle":
        var x = _to_f32(v)
        if x.__bool__():
            p.angle = x.value()
            return True
        return False
    if id == "iridescence":
        var x = _to_f32(v)
        if x.__bool__():
            p.iridescence = x.value()
            return True
        return False
    if id == "contrast":
        var x = _to_f32(v)
        if x.__bool__():
            p.contrast = x.value()
            return True
        return False
    if id == "anchor":
        var x = _to_choice(v, 2)
        if x.__bool__():
            var c = _fill_anchor_from(x.value())
            p.anchor = c.value()
            return True
        return False
    return False


def _liquid_metal_rust(p: LiquidMetalParams, id: String) -> Optional[String]:
    if id == "tint":
        return Optional[String](_rust_rgb(p.tint))
    if id == "light":
        return Optional[String](_rust_rgb(p.light))
    if id == "flow":
        return Optional[String](_rust_f32(p.flow))
    if id == "scale":
        return Optional[String](_rust_f32(p.scale))
    if id == "speed":
        return Optional[String](_rust_f32(p.speed))
    if id == "bevel":
        return Optional[String](_rust_f32(p.bevel))
    if id == "dome":
        return Optional[String](_rust_f32(p.dome))
    if id == "angle":
        return Optional[String](_rust_f32(p.angle))
    if id == "iridescence":
        return Optional[String](_rust_f32(p.iridescence))
    if id == "contrast":
        return Optional[String](_rust_f32(p.contrast))
    if id == "anchor":
        return Optional[String](_fill_anchor_rust(p.anchor))
    return Optional[String]()



def mesh_gradient_params() -> List[Param]:
    """`MeshGradientParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("colors", "Colours", ParamKind.Colors(2, 6)))
    out.append(Param("points", "Points", ParamKind.Points(6)))
    out.append(Param("drift", "Drift", ParamKind.Number(0.0, 0.4, 0.01, Unit.FRACTION)))
    out.append(Param("speed", "Speed", ParamKind.Number(0.0, 2.0, 0.01, Unit.PER_SECOND)))
    out.append(Param("sharpness", "Sharpness", ParamKind.Number(0.5, 4.0, 0.01, Unit.NONE)))
    out.append(Param("warp", "Warp", ParamKind.Number(0.0, 1.0, 0.01, Unit.NONE)))
    return out^


def _mesh_gradient_get(p: MeshGradientParams, id: String) -> Optional[Value]:
    if id == "colors":
        return Optional[Value](Value.Colors(p.colors.copy()))
    if id == "points":
        return Optional[Value](Value.Points(p.points.copy()))
    if id == "drift":
        return Optional[Value](Value.Number(p.drift))
    if id == "speed":
        return Optional[Value](Value.Number(p.speed))
    if id == "sharpness":
        return Optional[Value](Value.Number(p.sharpness))
    if id == "warp":
        return Optional[Value](Value.Number(p.warp))
    return Optional[Value]()


def _mesh_gradient_set(mut p: MeshGradientParams, id: String, v: Value) -> Bool:
    if id == "colors":
        var x = _to_stops(v)
        if x.__bool__():
            p.colors = x.value().copy()
            return True
        return False
    if id == "points":
        var x = _to_points(v)
        if x.__bool__():
            p.points = x.value().copy()
            return True
        return False
    if id == "drift":
        var x = _to_f32(v)
        if x.__bool__():
            p.drift = x.value()
            return True
        return False
    if id == "speed":
        var x = _to_f32(v)
        if x.__bool__():
            p.speed = x.value()
            return True
        return False
    if id == "sharpness":
        var x = _to_f32(v)
        if x.__bool__():
            p.sharpness = x.value()
            return True
        return False
    if id == "warp":
        var x = _to_f32(v)
        if x.__bool__():
            p.warp = x.value()
            return True
        return False
    return False


def _mesh_gradient_rust(p: MeshGradientParams, id: String) -> Optional[String]:
    if id == "colors":
        return Optional[String](_rust_stops(p.colors))
    if id == "points":
        return Optional[String](_rust_points(p.points))
    if id == "drift":
        return Optional[String](_rust_f32(p.drift))
    if id == "speed":
        return Optional[String](_rust_f32(p.speed))
    if id == "sharpness":
        return Optional[String](_rust_f32(p.sharpness))
    if id == "warp":
        return Optional[String](_rust_f32(p.warp))
    return Optional[String]()



def dither_params() -> List[Param]:
    """`DitherParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("pattern", "Pattern", ParamKind.ChoiceList(dither_pattern_choices())))
    out.append(Param("input", "Input", ParamKind.ChoiceList(fill_input_choices())))
    out.append(Param("colors", "Colours", ParamKind.Colors(2, 6)))
    out.append(Param("pixel", "Pixel", ParamKind.Number(0.5, 16.0, 0.5, Unit.PT)))
    out.append(Param("angle", "Angle", ParamKind.Number(-PI32, PI32, 0.01, Unit.RADIANS)))
    out.append(Param("scale", "Noise scale", ParamKind.Number(8.0, 400.0, 1.0, Unit.PT)))
    out.append(Param("speed", "Speed", ParamKind.Number(0.0, 2.0, 0.01, Unit.PER_SECOND)))
    out.append(Param("bias", "Bias", ParamKind.Number(-1.0, 1.0, 0.01, Unit.NONE)))
    out.append(Param("contrast", "Contrast", ParamKind.Number(0.2, 4.0, 0.01, Unit.NONE)))
    return out^


def _dither_get(p: DitherParams, id: String) -> Optional[Value]:
    if id == "pattern":
        return Optional[Value](Value.Choice(_dither_pattern_index(p.pattern)))
    if id == "input":
        return Optional[Value](Value.Choice(_fill_input_index(p.input)))
    if id == "colors":
        return Optional[Value](Value.Colors(p.colors.copy()))
    if id == "pixel":
        return Optional[Value](Value.Number(p.pixel))
    if id == "angle":
        return Optional[Value](Value.Number(p.angle))
    if id == "scale":
        return Optional[Value](Value.Number(p.scale))
    if id == "speed":
        return Optional[Value](Value.Number(p.speed))
    if id == "bias":
        return Optional[Value](Value.Number(p.bias))
    if id == "contrast":
        return Optional[Value](Value.Number(p.contrast))
    return Optional[Value]()


def _dither_set(mut p: DitherParams, id: String, v: Value) -> Bool:
    if id == "pattern":
        var x = _to_choice(v, 5)
        if x.__bool__():
            var c = _dither_pattern_from(x.value())
            p.pattern = c.value()
            return True
        return False
    if id == "input":
        var x = _to_choice(v, 5)
        if x.__bool__():
            var c = _fill_input_from(x.value())
            p.input = c.value()
            return True
        return False
    if id == "colors":
        var x = _to_stops(v)
        if x.__bool__():
            p.colors = x.value().copy()
            return True
        return False
    if id == "pixel":
        var x = _to_f32(v)
        if x.__bool__():
            p.pixel = x.value()
            return True
        return False
    if id == "angle":
        var x = _to_f32(v)
        if x.__bool__():
            p.angle = x.value()
            return True
        return False
    if id == "scale":
        var x = _to_f32(v)
        if x.__bool__():
            p.scale = x.value()
            return True
        return False
    if id == "speed":
        var x = _to_f32(v)
        if x.__bool__():
            p.speed = x.value()
            return True
        return False
    if id == "bias":
        var x = _to_f32(v)
        if x.__bool__():
            p.bias = x.value()
            return True
        return False
    if id == "contrast":
        var x = _to_f32(v)
        if x.__bool__():
            p.contrast = x.value()
            return True
        return False
    return False


def _dither_rust(p: DitherParams, id: String) -> Optional[String]:
    if id == "pattern":
        return Optional[String](_dither_pattern_rust(p.pattern))
    if id == "input":
        return Optional[String](_fill_input_rust(p.input))
    if id == "colors":
        return Optional[String](_rust_stops(p.colors))
    if id == "pixel":
        return Optional[String](_rust_f32(p.pixel))
    if id == "angle":
        return Optional[String](_rust_f32(p.angle))
    if id == "scale":
        return Optional[String](_rust_f32(p.scale))
    if id == "speed":
        return Optional[String](_rust_f32(p.speed))
    if id == "bias":
        return Optional[String](_rust_f32(p.bias))
    if id == "contrast":
        return Optional[String](_rust_f32(p.contrast))
    return Optional[String]()



def grain_gradient_params() -> List[Param]:
    """`GrainGradientParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("kind", "Kind", ParamKind.ChoiceList(gradient_kind_choices())))
    out.append(Param("colors", "Colours", ParamKind.Colors(2, 6)))
    out.append(Param("angle", "Angle", ParamKind.Number(-PI32, PI32, 0.01, Unit.RADIANS)))
    out.append(Param("center", "Centre", ParamKind.Point()))
    out.append(Param("amount", "Grain", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    out.append(Param("size", "Grain size", ParamKind.Number(0.5, 8.0, 0.25, Unit.PT)))
    out.append(Param("mono", "Mono", ParamKind.Toggle()))
    out.append(Param("fps", "Grain rate", ParamKind.Number(0.0, 30.0, 1.0, Unit.PER_SECOND)))
    return out^


def _grain_gradient_get(p: GrainGradientParams, id: String) -> Optional[Value]:
    if id == "kind":
        return Optional[Value](Value.Choice(_gradient_kind_index(p.kind)))
    if id == "colors":
        return Optional[Value](Value.Colors(p.colors.copy()))
    if id == "angle":
        return Optional[Value](Value.Number(p.angle))
    if id == "center":
        return Optional[Value](Value.Point(p.center))
    if id == "amount":
        return Optional[Value](Value.Number(p.amount))
    if id == "size":
        return Optional[Value](Value.Number(p.size))
    if id == "mono":
        return Optional[Value](Value.Toggle(p.mono))
    if id == "fps":
        return Optional[Value](Value.Number(p.fps))
    return Optional[Value]()


def _grain_gradient_set(mut p: GrainGradientParams, id: String, v: Value) -> Bool:
    if id == "kind":
        var x = _to_choice(v, 3)
        if x.__bool__():
            var c = _gradient_kind_from(x.value())
            p.kind = c.value()
            return True
        return False
    if id == "colors":
        var x = _to_stops(v)
        if x.__bool__():
            p.colors = x.value().copy()
            return True
        return False
    if id == "angle":
        var x = _to_f32(v)
        if x.__bool__():
            p.angle = x.value()
            return True
        return False
    if id == "center":
        var x = _to_point(v)
        if x.__bool__():
            p.center = x.value()
            return True
        return False
    if id == "amount":
        var x = _to_f32(v)
        if x.__bool__():
            p.amount = x.value()
            return True
        return False
    if id == "size":
        var x = _to_f32(v)
        if x.__bool__():
            p.size = x.value()
            return True
        return False
    if id == "mono":
        var x = _to_bool(v)
        if x.__bool__():
            p.mono = x.value()
            return True
        return False
    if id == "fps":
        var x = _to_f32(v)
        if x.__bool__():
            p.fps = x.value()
            return True
        return False
    return False


def _grain_gradient_rust(p: GrainGradientParams, id: String) -> Optional[String]:
    if id == "kind":
        return Optional[String](_gradient_kind_rust(p.kind))
    if id == "colors":
        return Optional[String](_rust_stops(p.colors))
    if id == "angle":
        return Optional[String](_rust_f32(p.angle))
    if id == "center":
        return Optional[String](_rust_point(p.center))
    if id == "amount":
        return Optional[String](_rust_f32(p.amount))
    if id == "size":
        return Optional[String](_rust_f32(p.size))
    if id == "mono":
        return Optional[String](_rust_bool(p.mono))
    if id == "fps":
        return Optional[String](_rust_f32(p.fps))
    return Optional[String]()



def fluted_glass_params() -> List[Param]:
    """`FlutedGlassParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("rib", "Rib width", ParamKind.Number(2.0, 64.0, 0.5, Unit.PT)))
    out.append(Param("angle", "Angle", ParamKind.Number(-PI32, PI32, 0.01, Unit.RADIANS)))
    out.append(Param("refraction", "Refraction", ParamKind.Number(0.0, 40.0, 0.5, Unit.PT)))
    out.append(Param("frost", "Frost", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    out.append(Param("dispersion", "Dispersion", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    out.append(Param("highlight", "Highlight", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    out.append(Param("tint", "Tint", ParamKind.Color()))
    out.append(Param("tint_amount", "Tint amount", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    return out^


def _fluted_glass_get(p: FlutedGlassParams, id: String) -> Optional[Value]:
    if id == "rib":
        return Optional[Value](Value.Number(p.rib))
    if id == "angle":
        return Optional[Value](Value.Number(p.angle))
    if id == "refraction":
        return Optional[Value](Value.Number(p.refraction))
    if id == "frost":
        return Optional[Value](Value.Number(p.frost))
    if id == "dispersion":
        return Optional[Value](Value.Number(p.dispersion))
    if id == "highlight":
        return Optional[Value](Value.Number(p.highlight))
    if id == "tint":
        return Optional[Value](Value.Color(p.tint))
    if id == "tint_amount":
        return Optional[Value](Value.Number(p.tint_amount))
    return Optional[Value]()


def _fluted_glass_set(mut p: FlutedGlassParams, id: String, v: Value) -> Bool:
    if id == "rib":
        var x = _to_f32(v)
        if x.__bool__():
            p.rib = x.value()
            return True
        return False
    if id == "angle":
        var x = _to_f32(v)
        if x.__bool__():
            p.angle = x.value()
            return True
        return False
    if id == "refraction":
        var x = _to_f32(v)
        if x.__bool__():
            p.refraction = x.value()
            return True
        return False
    if id == "frost":
        var x = _to_f32(v)
        if x.__bool__():
            p.frost = x.value()
            return True
        return False
    if id == "dispersion":
        var x = _to_f32(v)
        if x.__bool__():
            p.dispersion = x.value()
            return True
        return False
    if id == "highlight":
        var x = _to_f32(v)
        if x.__bool__():
            p.highlight = x.value()
            return True
        return False
    if id == "tint":
        var x = _to_rgb(v)
        if x.__bool__():
            p.tint = x.value()
            return True
        return False
    if id == "tint_amount":
        var x = _to_f32(v)
        if x.__bool__():
            p.tint_amount = x.value()
            return True
        return False
    return False


def _fluted_glass_rust(p: FlutedGlassParams, id: String) -> Optional[String]:
    if id == "rib":
        return Optional[String](_rust_f32(p.rib))
    if id == "angle":
        return Optional[String](_rust_f32(p.angle))
    if id == "refraction":
        return Optional[String](_rust_f32(p.refraction))
    if id == "frost":
        return Optional[String](_rust_f32(p.frost))
    if id == "dispersion":
        return Optional[String](_rust_f32(p.dispersion))
    if id == "highlight":
        return Optional[String](_rust_f32(p.highlight))
    if id == "tint":
        return Optional[String](_rust_rgb(p.tint))
    if id == "tint_amount":
        return Optional[String](_rust_f32(p.tint_amount))
    return Optional[String]()



def metaball_params() -> List[Param]:
    """`MetaballParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("colors", "Colours", ParamKind.Colors(1, 6)))
    out.append(Param("base", "Base", ParamKind.Color()))
    out.append(Param("count", "Count", ParamKind.Count(1, 8)))
    out.append(Param("size", "Size", ParamKind.Number(0.05, 0.5, 0.01, Unit.FRACTION)))
    out.append(Param("speed", "Speed", ParamKind.Number(0.0, 2.0, 0.01, Unit.PER_SECOND)))
    out.append(Param("gloss", "Gloss", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    return out^


def _metaball_get(p: MetaballParams, id: String) -> Optional[Value]:
    if id == "colors":
        return Optional[Value](Value.Colors(p.colors.copy()))
    if id == "base":
        return Optional[Value](Value.Color(p.base))
    if id == "count":
        return Optional[Value](Value.Count(p.count))
    if id == "size":
        return Optional[Value](Value.Number(p.size))
    if id == "speed":
        return Optional[Value](Value.Number(p.speed))
    if id == "gloss":
        return Optional[Value](Value.Number(p.gloss))
    return Optional[Value]()


def _metaball_set(mut p: MetaballParams, id: String, v: Value) -> Bool:
    if id == "colors":
        var x = _to_stops(v)
        if x.__bool__():
            p.colors = x.value().copy()
            return True
        return False
    if id == "base":
        var x = _to_rgb(v)
        if x.__bool__():
            p.base = x.value()
            return True
        return False
    if id == "count":
        var x = _to_u32(v)
        if x.__bool__():
            p.count = x.value()
            return True
        return False
    if id == "size":
        var x = _to_f32(v)
        if x.__bool__():
            p.size = x.value()
            return True
        return False
    if id == "speed":
        var x = _to_f32(v)
        if x.__bool__():
            p.speed = x.value()
            return True
        return False
    if id == "gloss":
        var x = _to_f32(v)
        if x.__bool__():
            p.gloss = x.value()
            return True
        return False
    return False


def _metaball_rust(p: MetaballParams, id: String) -> Optional[String]:
    if id == "colors":
        return Optional[String](_rust_stops(p.colors))
    if id == "base":
        return Optional[String](_rust_rgb(p.base))
    if id == "count":
        return Optional[String](String(p.count))
    if id == "size":
        return Optional[String](_rust_f32(p.size))
    if id == "speed":
        return Optional[String](_rust_f32(p.speed))
    if id == "gloss":
        return Optional[String](_rust_f32(p.gloss))
    return Optional[String]()



def swirl_params() -> List[Param]:
    """`SwirlParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("colors", "Colours", ParamKind.Colors(2, 6)))
    out.append(Param("scale", "Scale", ParamKind.Number(16.0, 480.0, 1.0, Unit.PT)))
    out.append(Param("speed", "Speed", ParamKind.Number(0.0, 2.0, 0.01, Unit.PER_SECOND)))
    out.append(Param("twist", "Twist", ParamKind.Number(-2.0, 2.0, 0.01, Unit.NONE)))
    out.append(Param("warp", "Warp", ParamKind.Number(0.0, 2.5, 0.01, Unit.NONE)))
    return out^


def _swirl_get(p: SwirlParams, id: String) -> Optional[Value]:
    if id == "colors":
        return Optional[Value](Value.Colors(p.colors.copy()))
    if id == "scale":
        return Optional[Value](Value.Number(p.scale))
    if id == "speed":
        return Optional[Value](Value.Number(p.speed))
    if id == "twist":
        return Optional[Value](Value.Number(p.twist))
    if id == "warp":
        return Optional[Value](Value.Number(p.warp))
    return Optional[Value]()


def _swirl_set(mut p: SwirlParams, id: String, v: Value) -> Bool:
    if id == "colors":
        var x = _to_stops(v)
        if x.__bool__():
            p.colors = x.value().copy()
            return True
        return False
    if id == "scale":
        var x = _to_f32(v)
        if x.__bool__():
            p.scale = x.value()
            return True
        return False
    if id == "speed":
        var x = _to_f32(v)
        if x.__bool__():
            p.speed = x.value()
            return True
        return False
    if id == "twist":
        var x = _to_f32(v)
        if x.__bool__():
            p.twist = x.value()
            return True
        return False
    if id == "warp":
        var x = _to_f32(v)
        if x.__bool__():
            p.warp = x.value()
            return True
        return False
    return False


def _swirl_rust(p: SwirlParams, id: String) -> Optional[String]:
    if id == "colors":
        return Optional[String](_rust_stops(p.colors))
    if id == "scale":
        return Optional[String](_rust_f32(p.scale))
    if id == "speed":
        return Optional[String](_rust_f32(p.speed))
    if id == "twist":
        return Optional[String](_rust_f32(p.twist))
    if id == "warp":
        return Optional[String](_rust_f32(p.warp))
    return Optional[String]()



def voronoi_params() -> List[Param]:
    """`VoronoiParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("colors", "Colours", ParamKind.Colors(1, 6)))
    out.append(Param("edge_color", "Seam colour", ParamKind.Color()))
    out.append(Param("scale", "Cell size", ParamKind.Number(6.0, 200.0, 1.0, Unit.PT)))
    out.append(Param("speed", "Speed", ParamKind.Number(0.0, 2.0, 0.01, Unit.PER_SECOND)))
    out.append(Param("edge", "Seam", ParamKind.Number(0.0, 8.0, 0.25, Unit.PT)))
    out.append(Param("depth", "Depth", ParamKind.Number(0.0, 1.0, 0.01, Unit.FRACTION)))
    return out^


def _voronoi_get(p: VoronoiParams, id: String) -> Optional[Value]:
    if id == "colors":
        return Optional[Value](Value.Colors(p.colors.copy()))
    if id == "edge_color":
        return Optional[Value](Value.Color(p.edge_color))
    if id == "scale":
        return Optional[Value](Value.Number(p.scale))
    if id == "speed":
        return Optional[Value](Value.Number(p.speed))
    if id == "edge":
        return Optional[Value](Value.Number(p.edge))
    if id == "depth":
        return Optional[Value](Value.Number(p.depth))
    return Optional[Value]()


def _voronoi_set(mut p: VoronoiParams, id: String, v: Value) -> Bool:
    if id == "colors":
        var x = _to_stops(v)
        if x.__bool__():
            p.colors = x.value().copy()
            return True
        return False
    if id == "edge_color":
        var x = _to_rgb(v)
        if x.__bool__():
            p.edge_color = x.value()
            return True
        return False
    if id == "scale":
        var x = _to_f32(v)
        if x.__bool__():
            p.scale = x.value()
            return True
        return False
    if id == "speed":
        var x = _to_f32(v)
        if x.__bool__():
            p.speed = x.value()
            return True
        return False
    if id == "edge":
        var x = _to_f32(v)
        if x.__bool__():
            p.edge = x.value()
            return True
        return False
    if id == "depth":
        var x = _to_f32(v)
        if x.__bool__():
            p.depth = x.value()
            return True
        return False
    return False


def _voronoi_rust(p: VoronoiParams, id: String) -> Optional[String]:
    if id == "colors":
        return Optional[String](_rust_stops(p.colors))
    if id == "edge_color":
        return Optional[String](_rust_rgb(p.edge_color))
    if id == "scale":
        return Optional[String](_rust_f32(p.scale))
    if id == "speed":
        return Optional[String](_rust_f32(p.speed))
    if id == "edge":
        return Optional[String](_rust_f32(p.edge))
    if id == "depth":
        return Optional[String](_rust_f32(p.depth))
    return Optional[String]()



def wave_params() -> List[Param]:
    """`WaveParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("colors", "Colours", ParamKind.Colors(2, 6)))
    out.append(Param("amplitude", "Amplitude", ParamKind.Number(0.0, 0.25, 0.005, Unit.FRACTION)))
    out.append(Param("frequency", "Frequency", ParamKind.Number(0.2, 6.0, 0.05, Unit.NONE)))
    out.append(Param("speed", "Speed", ParamKind.Number(0.0, 2.0, 0.01, Unit.PER_SECOND)))
    out.append(Param("angle", "Angle", ParamKind.Number(-PI32, PI32, 0.01, Unit.RADIANS)))
    out.append(Param("softness", "Softness", ParamKind.Number(0.0, 0.1, 0.001, Unit.FRACTION)))
    return out^


def _wave_get(p: WaveParams, id: String) -> Optional[Value]:
    if id == "colors":
        return Optional[Value](Value.Colors(p.colors.copy()))
    if id == "amplitude":
        return Optional[Value](Value.Number(p.amplitude))
    if id == "frequency":
        return Optional[Value](Value.Number(p.frequency))
    if id == "speed":
        return Optional[Value](Value.Number(p.speed))
    if id == "angle":
        return Optional[Value](Value.Number(p.angle))
    if id == "softness":
        return Optional[Value](Value.Number(p.softness))
    return Optional[Value]()


def _wave_set(mut p: WaveParams, id: String, v: Value) -> Bool:
    if id == "colors":
        var x = _to_stops(v)
        if x.__bool__():
            p.colors = x.value().copy()
            return True
        return False
    if id == "amplitude":
        var x = _to_f32(v)
        if x.__bool__():
            p.amplitude = x.value()
            return True
        return False
    if id == "frequency":
        var x = _to_f32(v)
        if x.__bool__():
            p.frequency = x.value()
            return True
        return False
    if id == "speed":
        var x = _to_f32(v)
        if x.__bool__():
            p.speed = x.value()
            return True
        return False
    if id == "angle":
        var x = _to_f32(v)
        if x.__bool__():
            p.angle = x.value()
            return True
        return False
    if id == "softness":
        var x = _to_f32(v)
        if x.__bool__():
            p.softness = x.value()
            return True
        return False
    return False


def _wave_rust(p: WaveParams, id: String) -> Optional[String]:
    if id == "colors":
        return Optional[String](_rust_stops(p.colors))
    if id == "amplitude":
        return Optional[String](_rust_f32(p.amplitude))
    if id == "frequency":
        return Optional[String](_rust_f32(p.frequency))
    if id == "speed":
        return Optional[String](_rust_f32(p.speed))
    if id == "angle":
        return Optional[String](_rust_f32(p.angle))
    if id == "softness":
        return Optional[String](_rust_f32(p.softness))
    return Optional[String]()



def halftone_params() -> List[Param]:
    """`HalftoneParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("input", "Input", ParamKind.ChoiceList(fill_input_choices())))
    out.append(Param("ink", "Ink", ParamKind.Color()))
    out.append(Param("base", "Base", ParamKind.Color()))
    out.append(Param("cell", "Dot pitch", ParamKind.Number(2.0, 32.0, 0.5, Unit.PT)))
    out.append(Param("angle", "Screen angle", ParamKind.Number(-PI32, PI32, 0.01, Unit.RADIANS)))
    out.append(Param("ramp_angle", "Ramp angle", ParamKind.Number(-PI32, PI32, 0.01, Unit.RADIANS)))
    out.append(Param("scale", "Noise scale", ParamKind.Number(8.0, 400.0, 1.0, Unit.PT)))
    out.append(Param("speed", "Speed", ParamKind.Number(0.0, 2.0, 0.01, Unit.PER_SECOND)))
    out.append(Param("bias", "Bias", ParamKind.Number(-1.0, 1.0, 0.01, Unit.NONE)))
    out.append(Param("contrast", "Contrast", ParamKind.Number(0.2, 4.0, 0.01, Unit.NONE)))
    return out^


def _halftone_get(p: HalftoneParams, id: String) -> Optional[Value]:
    if id == "input":
        return Optional[Value](Value.Choice(_fill_input_index(p.input)))
    if id == "ink":
        return Optional[Value](Value.Color(p.ink))
    if id == "base":
        return Optional[Value](Value.Color(p.base))
    if id == "cell":
        return Optional[Value](Value.Number(p.cell))
    if id == "angle":
        return Optional[Value](Value.Number(p.angle))
    if id == "ramp_angle":
        return Optional[Value](Value.Number(p.ramp_angle))
    if id == "scale":
        return Optional[Value](Value.Number(p.scale))
    if id == "speed":
        return Optional[Value](Value.Number(p.speed))
    if id == "bias":
        return Optional[Value](Value.Number(p.bias))
    if id == "contrast":
        return Optional[Value](Value.Number(p.contrast))
    return Optional[Value]()


def _halftone_set(mut p: HalftoneParams, id: String, v: Value) -> Bool:
    if id == "input":
        var x = _to_choice(v, 5)
        if x.__bool__():
            var c = _fill_input_from(x.value())
            p.input = c.value()
            return True
        return False
    if id == "ink":
        var x = _to_rgb(v)
        if x.__bool__():
            p.ink = x.value()
            return True
        return False
    if id == "base":
        var x = _to_rgb(v)
        if x.__bool__():
            p.base = x.value()
            return True
        return False
    if id == "cell":
        var x = _to_f32(v)
        if x.__bool__():
            p.cell = x.value()
            return True
        return False
    if id == "angle":
        var x = _to_f32(v)
        if x.__bool__():
            p.angle = x.value()
            return True
        return False
    if id == "ramp_angle":
        var x = _to_f32(v)
        if x.__bool__():
            p.ramp_angle = x.value()
            return True
        return False
    if id == "scale":
        var x = _to_f32(v)
        if x.__bool__():
            p.scale = x.value()
            return True
        return False
    if id == "speed":
        var x = _to_f32(v)
        if x.__bool__():
            p.speed = x.value()
            return True
        return False
    if id == "bias":
        var x = _to_f32(v)
        if x.__bool__():
            p.bias = x.value()
            return True
        return False
    if id == "contrast":
        var x = _to_f32(v)
        if x.__bool__():
            p.contrast = x.value()
            return True
        return False
    return False


def _halftone_rust(p: HalftoneParams, id: String) -> Optional[String]:
    if id == "input":
        return Optional[String](_fill_input_rust(p.input))
    if id == "ink":
        return Optional[String](_rust_rgb(p.ink))
    if id == "base":
        return Optional[String](_rust_rgb(p.base))
    if id == "cell":
        return Optional[String](_rust_f32(p.cell))
    if id == "angle":
        return Optional[String](_rust_f32(p.angle))
    if id == "ramp_angle":
        return Optional[String](_rust_f32(p.ramp_angle))
    if id == "scale":
        return Optional[String](_rust_f32(p.scale))
    if id == "speed":
        return Optional[String](_rust_f32(p.speed))
    if id == "bias":
        return Optional[String](_rust_f32(p.bias))
    if id == "contrast":
        return Optional[String](_rust_f32(p.contrast))
    return Optional[String]()



def plastic_params() -> List[Param]:
    """`PlasticParams::PARAMS`."""
    var out = List[Param]()
    out.append(Param("color", "Colour", ParamKind.Color()))
    out.append(Param("roughness", "Roughness", ParamKind.Number(0.05, 1.0, 0.01, Unit.FRACTION)))
    out.append(Param("dome", "Dome", ParamKind.Number(-1.0, 1.0, 0.01, Unit.NONE)))
    out.append(Param("bevel", "Bevel", ParamKind.Number(0.0, 48.0, 0.5, Unit.PT)))
    out.append(Param("angle", "Light angle", ParamKind.Number(-PI32, PI32, 0.01, Unit.RADIANS)))
    return out^


def _plastic_get(p: PlasticParams, id: String) -> Optional[Value]:
    if id == "color":
        return Optional[Value](Value.Color(p.color))
    if id == "roughness":
        return Optional[Value](Value.Number(p.roughness))
    if id == "dome":
        return Optional[Value](Value.Number(p.dome))
    if id == "bevel":
        return Optional[Value](Value.Number(p.bevel))
    if id == "angle":
        return Optional[Value](Value.Number(p.angle))
    return Optional[Value]()


def _plastic_set(mut p: PlasticParams, id: String, v: Value) -> Bool:
    if id == "color":
        var x = _to_rgb(v)
        if x.__bool__():
            p.color = x.value()
            return True
        return False
    if id == "roughness":
        var x = _to_f32(v)
        if x.__bool__():
            p.roughness = x.value()
            return True
        return False
    if id == "dome":
        var x = _to_f32(v)
        if x.__bool__():
            p.dome = x.value()
            return True
        return False
    if id == "bevel":
        var x = _to_f32(v)
        if x.__bool__():
            p.bevel = x.value()
            return True
        return False
    if id == "angle":
        var x = _to_f32(v)
        if x.__bool__():
            p.angle = x.value()
            return True
        return False
    return False


def _plastic_rust(p: PlasticParams, id: String) -> Optional[String]:
    if id == "color":
        return Optional[String](_rust_rgb(p.color))
    if id == "roughness":
        return Optional[String](_rust_f32(p.roughness))
    if id == "dome":
        return Optional[String](_rust_f32(p.dome))
    if id == "bevel":
        return Optional[String](_rust_f32(p.bevel))
    if id == "angle":
        return Optional[String](_rust_f32(p.angle))
    return Optional[String]()


def _fill_input_rust(v: FillInput) -> String:
    return fill_input_choices()[_fill_input_index(v)].rust

def _dither_pattern_rust(v: DitherPattern) -> String:
    return dither_pattern_choices()[_dither_pattern_index(v)].rust

def _gradient_kind_rust(v: GradientKind) -> String:
    return gradient_kind_choices()[_gradient_kind_index(v)].rust

def _fill_anchor_rust(v: FillAnchor) -> String:
    return fill_anchor_choices()[_fill_anchor_index(v)].rust


# ---------------------------------------------------------------- FillStyle dispatch (get_param etc.)

def _style_get(s: FillStyle, id: String) -> Optional[Value]:
    match s:
        case FillStyle.LiquidMetal(p):
            return _liquid_metal_get(p, id)
        case FillStyle.MeshGradient(p):
            return _mesh_gradient_get(p, id)
        case FillStyle.Dither(p):
            return _dither_get(p, id)
        case FillStyle.GrainGradient(p):
            return _grain_gradient_get(p, id)
        case FillStyle.FlutedGlass(p):
            return _fluted_glass_get(p, id)
        case FillStyle.Metaballs(p):
            return _metaball_get(p, id)
        case FillStyle.Swirl(p):
            return _swirl_get(p, id)
        case FillStyle.Voronoi(p):
            return _voronoi_get(p, id)
        case FillStyle.Waves(p):
            return _wave_get(p, id)
        case FillStyle.Halftone(p):
            return _halftone_get(p, id)
        case FillStyle.Plastic(p):
            return _plastic_get(p, id)

def _style_rust(s: FillStyle, id: String) -> Optional[String]:
    match s:
        case FillStyle.LiquidMetal(p):
            return _liquid_metal_rust(p, id)
        case FillStyle.MeshGradient(p):
            return _mesh_gradient_rust(p, id)
        case FillStyle.Dither(p):
            return _dither_rust(p, id)
        case FillStyle.GrainGradient(p):
            return _grain_gradient_rust(p, id)
        case FillStyle.FlutedGlass(p):
            return _fluted_glass_rust(p, id)
        case FillStyle.Metaballs(p):
            return _metaball_rust(p, id)
        case FillStyle.Swirl(p):
            return _swirl_rust(p, id)
        case FillStyle.Voronoi(p):
            return _voronoi_rust(p, id)
        case FillStyle.Waves(p):
            return _wave_rust(p, id)
        case FillStyle.Halftone(p):
            return _halftone_rust(p, id)
        case FillStyle.Plastic(p):
            return _plastic_rust(p, id)

def _style_with(s: FillStyle, id: String, v: Value) -> Tuple[Bool, FillStyle]:
    """`FillStyle::set_param`: the style with the param set, and whether it was set (the style is
    returned unchanged when it was not)."""
    match s:
        case FillStyle.LiquidMetal(p):
            var q = p.copy()
            var ok = _liquid_metal_set(q, id, v)
            return (ok, FillStyle.LiquidMetal(q^))
        case FillStyle.MeshGradient(p):
            var q = p.copy()
            var ok = _mesh_gradient_set(q, id, v)
            return (ok, FillStyle.MeshGradient(q^))
        case FillStyle.Dither(p):
            var q = p.copy()
            var ok = _dither_set(q, id, v)
            return (ok, FillStyle.Dither(q^))
        case FillStyle.GrainGradient(p):
            var q = p.copy()
            var ok = _grain_gradient_set(q, id, v)
            return (ok, FillStyle.GrainGradient(q^))
        case FillStyle.FlutedGlass(p):
            var q = p.copy()
            var ok = _fluted_glass_set(q, id, v)
            return (ok, FillStyle.FlutedGlass(q^))
        case FillStyle.Metaballs(p):
            var q = p.copy()
            var ok = _metaball_set(q, id, v)
            return (ok, FillStyle.Metaballs(q^))
        case FillStyle.Swirl(p):
            var q = p.copy()
            var ok = _swirl_set(q, id, v)
            return (ok, FillStyle.Swirl(q^))
        case FillStyle.Voronoi(p):
            var q = p.copy()
            var ok = _voronoi_set(q, id, v)
            return (ok, FillStyle.Voronoi(q^))
        case FillStyle.Waves(p):
            var q = p.copy()
            var ok = _wave_set(q, id, v)
            return (ok, FillStyle.Waves(q^))
        case FillStyle.Halftone(p):
            var q = p.copy()
            var ok = _halftone_set(q, id, v)
            return (ok, FillStyle.Halftone(q^))
        case FillStyle.Plastic(p):
            var q = p.copy()
            var ok = _plastic_set(q, id, v)
            return (ok, FillStyle.Plastic(q^))


# ---------------------------------------------------------------- presets and the table

def _make_style(style_index: Int, key: String) -> FillStyle:
    """The preset constructor `key` of style `style_index` (Rust `Preset::make`)."""
    if style_index == 0 and key == "chrome":
        return FillStyle.LiquidMetal(LiquidMetalParams.chrome())
    if style_index == 0 and key == "gold":
        return FillStyle.LiquidMetal(LiquidMetalParams.gold())
    if style_index == 0 and key == "rose":
        return FillStyle.LiquidMetal(LiquidMetalParams.rose())
    if style_index == 0 and key == "gunmetal":
        return FillStyle.LiquidMetal(LiquidMetalParams.gunmetal())
    if style_index == 1 and key == "dusk":
        return FillStyle.MeshGradient(MeshGradientParams.dusk())
    if style_index == 1 and key == "lagoon":
        return FillStyle.MeshGradient(MeshGradientParams.lagoon())
    if style_index == 1 and key == "orchid":
        return FillStyle.MeshGradient(MeshGradientParams.orchid())
    if style_index == 1 and key == "graphite":
        return FillStyle.MeshGradient(MeshGradientParams.graphite())
    if style_index == 2 and key == "bayer":
        return FillStyle.Dither(DitherParams.bayer())
    if style_index == 2 and key == "handheld":
        return FillStyle.Dither(DitherParams.handheld())
    if style_index == 2 and key == "grain":
        return FillStyle.Dither(DitherParams.grain())
    if style_index == 2 and key == "backdrop":
        return FillStyle.Dither(DitherParams.backdrop())
    if style_index == 3 and key == "ember":
        return FillStyle.GrainGradient(GrainGradientParams.ember())
    if style_index == 3 and key == "halo":
        return FillStyle.GrainGradient(GrainGradientParams.halo())
    if style_index == 3 and key == "sweep":
        return FillStyle.GrainGradient(GrainGradientParams.sweep())
    if style_index == 4 and key == "reeded":
        return FillStyle.FlutedGlass(FlutedGlassParams.reeded())
    if style_index == 4 and key == "fine":
        return FillStyle.FlutedGlass(FlutedGlassParams.fine())
    if style_index == 4 and key == "frosted":
        return FillStyle.FlutedGlass(FlutedGlassParams.frosted())
    if style_index == 4 and key == "wide":
        return FillStyle.FlutedGlass(FlutedGlassParams.wide())
    if style_index == 5 and key == "lava":
        return FillStyle.Metaballs(MetaballParams.lava())
    if style_index == 5 and key == "mint":
        return FillStyle.Metaballs(MetaballParams.mint())
    if style_index == 6 and key == "ink":
        return FillStyle.Swirl(SwirlParams.ink())
    if style_index == 6 and key == "marble":
        return FillStyle.Swirl(SwirlParams.marble())
    if style_index == 7 and key == "cells":
        return FillStyle.Voronoi(VoronoiParams.cells())
    if style_index == 7 and key == "stained":
        return FillStyle.Voronoi(VoronoiParams.stained())
    if style_index == 8 and key == "sea":
        return FillStyle.Waves(WaveParams.sea())
    if style_index == 8 and key == "dunes":
        return FillStyle.Waves(WaveParams.dunes())
    if style_index == 9 and key == "print_":
        return FillStyle.Halftone(HalftoneParams.print_())
    if style_index == 9 and key == "backdrop":
        return FillStyle.Halftone(HalftoneParams.backdrop())
    if style_index == 10 and key == "glossy":
        return FillStyle.Plastic(PlasticParams.glossy())
    if style_index == 10 and key == "matte":
        return FillStyle.Plastic(PlasticParams.matte())
    if style_index == 10 and key == "dished":
        return FillStyle.Plastic(PlasticParams.dished())
    return FillStyle.LiquidMetal(LiquidMetalParams.default())


def fill_styles() -> List[StyleInfo]:
    """Every fill style, in catalog order (`FILL_STYLES`)."""
    var out = List[StyleInfo]()
    var p0 = List[Preset]()
    p0.append(Preset("chrome", "Chrome", "LiquidMetalParams::chrome()", 0, "chrome"))
    p0.append(Preset("gold", "Gold", "LiquidMetalParams::gold()", 0, "gold"))
    p0.append(Preset("rose", "Rose gold", "LiquidMetalParams::rose()", 0, "rose"))
    p0.append(Preset("gunmetal", "Gunmetal", "LiquidMetalParams::gunmetal()", 0, "gunmetal"))
    out.append(StyleInfo("liquid_metal", "Liquid metal", "Polished metal reflecting a studio, flowing like liquid. Works as a fill or a tube-like border.", "LiquidMetalParams", liquid_metal_params(), p0^, False))
    var p1 = List[Preset]()
    p1.append(Preset("dusk", "Dusk", "MeshGradientParams::dusk()", 1, "dusk"))
    p1.append(Preset("lagoon", "Lagoon", "MeshGradientParams::lagoon()", 1, "lagoon"))
    p1.append(Preset("orchid", "Orchid", "MeshGradientParams::orchid()", 1, "orchid"))
    p1.append(Preset("graphite", "Graphite", "MeshGradientParams::graphite()", 1, "graphite"))
    out.append(StyleInfo("mesh_gradient", "Mesh gradient", "Up to six colours pinned to slowly drifting points, blended in OKLab.", "MeshGradientParams", mesh_gradient_params(), p1^, False))
    var p2 = List[Preset]()
    p2.append(Preset("bayer", "Bayer", "DitherParams::bayer()", 2, "bayer"))
    p2.append(Preset("handheld", "Handheld", "DitherParams::handheld()", 2, "handheld"))
    p2.append(Preset("grain", "Blue noise", "DitherParams::grain()", 2, "grain"))
    p2.append(Preset("backdrop", "Backdrop", "DitherParams::backdrop()", 2, "backdrop"))
    out.append(StyleInfo("dither", "Dither", "Bayer or blue-noise dithering of a ramp, noise, the backdrop or an image into a palette.", "DitherParams", dither_params(), p2^, True))
    var p3 = List[Preset]()
    p3.append(Preset("ember", "Ember", "GrainGradientParams::ember()", 3, "ember"))
    p3.append(Preset("halo", "Halo", "GrainGradientParams::halo()", 3, "halo"))
    p3.append(Preset("sweep", "Sweep", "GrainGradientParams::sweep()", 3, "sweep"))
    out.append(StyleInfo("grain_gradient", "Grain gradient", "A linear, radial or conic gradient scattered into film grain.", "GrainGradientParams", grain_gradient_params(), p3^, False))
    var p4 = List[Preset]()
    p4.append(Preset("reeded", "Reeded", "FlutedGlassParams::reeded()", 4, "reeded"))
    p4.append(Preset("fine", "Fine", "FlutedGlassParams::fine()", 4, "fine"))
    p4.append(Preset("frosted", "Frosted", "FlutedGlassParams::frosted()", 4, "frosted"))
    p4.append(Preset("wide", "Wide", "FlutedGlassParams::wide()", 4, "wide"))
    out.append(StyleInfo("fluted_glass", "Fluted glass", "Reeded glass over the backdrop: each rib shows a squeezed, flipped strip of what is behind.", "FlutedGlassParams", fluted_glass_params(), p4^, True))
    var p5 = List[Preset]()
    p5.append(Preset("lava", "Lava", "MetaballParams::lava()", 5, "lava"))
    p5.append(Preset("mint", "Mint", "MetaballParams::mint()", 5, "mint"))
    out.append(StyleInfo("metaballs", "Metaballs", "Glossy blobs that drift and merge.", "MetaballParams", metaball_params(), p5^, False))
    var p6 = List[Preset]()
    p6.append(Preset("ink", "Ink", "SwirlParams::ink()", 6, "ink"))
    p6.append(Preset("marble", "Marble", "SwirlParams::marble()", 6, "marble"))
    out.append(StyleInfo("swirl", "Swirl", "Colours stirred into a slow swirl.", "SwirlParams", swirl_params(), p6^, False))
    var p7 = List[Preset]()
    p7.append(Preset("cells", "Cells", "VoronoiParams::cells()", 7, "cells"))
    p7.append(Preset("stained", "Stained glass", "VoronoiParams::stained()", 7, "stained"))
    out.append(StyleInfo("voronoi", "Voronoi", "Cells around drifting seed points, with seams.", "VoronoiParams", voronoi_params(), p7^, False))
    var p8 = List[Preset]()
    p8.append(Preset("sea", "Sea", "WaveParams::sea()", 8, "sea"))
    p8.append(Preset("dunes", "Dunes", "WaveParams::dunes()", 8, "dunes"))
    out.append(StyleInfo("waves", "Waves", "Layered bands of colour with rolling edges.", "WaveParams", wave_params(), p8^, False))
    var p9 = List[Preset]()
    p9.append(Preset("print", "Print", "HalftoneParams::print()", 9, "print_"))
    p9.append(Preset("backdrop", "Backdrop", "HalftoneParams::backdrop()", 9, "backdrop"))
    out.append(StyleInfo("halftone", "Halftone", "Print dots on a rotated screen, sized by a ramp, noise, the backdrop or an image.", "HalftoneParams", halftone_params(), p9^, True))
    var p10 = List[Preset]()
    p10.append(Preset("glossy", "Glossy", "PlasticParams::glossy()", 10, "glossy"))
    p10.append(Preset("matte", "Matte", "PlasticParams::matte()", 10, "matte"))
    p10.append(Preset("dished", "Dished", "PlasticParams::dished()", 10, "dished"))
    out.append(StyleInfo("plastic", "Plastic", "Moulded plastic under a soft light: glossy to matte, domed or dished, with a rolled rim.", "PlasticParams", plastic_params(), p10^, False))
    return out^


def fill_style(id: String) -> Optional[StyleInfo]:
    """The catalog entry with this id (`fill_style`)."""
    for s in fill_styles():
        if s.id == id:
            return Optional[StyleInfo](s.copy())
    return Optional[StyleInfo]()


# ---------------------------------------------------------------- FillParams by id


def fill_info(p: FillParams) -> StyleInfo:
    """This style's catalog entry (`FillParams::info`)."""
    return fill_styles()[p.style.index()].copy()


def fill_get(p: FillParams, id: String) -> Optional[Value]:
    """A param's value, common or the style's own, by id (`FillParams::get`)."""
    if id == "border":
        return Optional[Value](Value.Number(p.border))
    if id == "intensity":
        return Optional[Value](Value.Number(p.intensity))
    return _style_get(p.style, id)


def fill_set(mut p: FillParams, id: String, v: Value) -> Bool:
    """Set a param by id. False when the id is unknown or the value has the wrong kind (`FillParams::set`)."""
    if id == "border":
        var x = _to_f32(v)
        if x.__bool__():
            p.border = x.value()
            return True
        return False
    if id == "intensity":
        var x = _to_f32(v)
        if x.__bool__():
            p.intensity = x.value()
            return True
        return False
    var r = _style_with(p.style, id, v)
    if r[0]:
        p.style = r[1].copy()
    return r[0]


def fill_to_rust(p: FillParams) -> String:
    """Rust that rebuilds these params: `Fx::fill(...)`, written against the closest preset
    (`FillParams::to_rust`)."""
    var info = fill_info(p)
    var best_count = -1
    var best_preset = Preset("", "", "", 0, "")
    var best_base = FillStyle.LiquidMetal(LiquidMetalParams.default())
    for pr in info.presets:
        var base = pr.style()
        var count = 0
        for q in info.params:
            if not _opt_value_eq(_style_get(base, q.id), _style_get(p.style, q.id)):
                count += 1
        if best_count < 0 or count < best_count:
            best_count = count
            best_preset = pr.copy()
            best_base = base.copy()
    var count = best_count
    var out = String("Fx::fill(")
    var wrote_field = False
    if count > 0:
        for q in info.params:
            if not _opt_value_eq(_style_get(best_base, q.id), _style_get(p.style, q.id)):
                var v = _style_rust(p.style, q.id)
                if v.__bool__():
                    if not wrote_field:
                        out += info.rust + " { "
                        wrote_field = True
                    else:
                        out += ", "
                    out += q.id + ": " + v.value()
    if wrote_field:
        out += ", .." + best_preset.rust + " }"
    else:
        out += best_preset.rust
    if p.border != 0.0:
        out += ".border(" + _rust_f32(p.border) + ")"
    if p.intensity != 1.0:
        out += ".intensity(" + _rust_f32(p.intensity) + ")"
    return out + ")"

