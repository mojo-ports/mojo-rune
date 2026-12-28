# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/fill/styles.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# The eleven fill styles' params, each with its primary preset (`default()` returns it), named
# presets, and the struct defaults. Each style's Rust `params!` metadata (labels, ranges, `ParamKind`)
# is in catalog.mojo (111.3 run 3, generated from fill/styles.rs), with the `Value` machinery.
# `fill_style!` macro: the struct, `Default`, the primary preset, presets built on it with `..primary()`,
# and the `anchor` builder (LiquidMetal only). Here each preset copies the primary and overrides fields.

from rune_fx.lib import PI32, Rgb, rgb
from rune_fx.fill.mod import Stops, FillAnchor, FillInput, DitherPattern, GradientKind, MAX_STOPS

comptime F2 = SIMD[DType.float32, 2]


def _mesh_points() -> List[F2]:
    var out = List[F2]()
    out.append(F2(0.12, 0.18))
    out.append(F2(0.86, 0.12))
    out.append(F2(0.5, 0.55))
    out.append(F2(0.14, 0.9))
    out.append(F2(0.9, 0.86))
    out.append(F2(0.62, 0.3))
    return out^


@fieldwise_init
struct LiquidMetalParams(Copyable, ImplicitlyCopyable):
    var tint: Rgb
    var light: Rgb
    var flow: Float32
    var scale: Float32
    var speed: Float32
    var bevel: Float32
    var dome: Float32
    var angle: Float32
    var iridescence: Float32
    var contrast: Float32
    var anchor: FillAnchor

    @staticmethod
    def chrome() -> LiquidMetalParams:
        return LiquidMetalParams(
            rgb(0xE9ECF0), rgb(0xFFFFFF), 0.6, 100.0, 0.35, 14.0, 0.55, -0.12, 0.08, 1.0, FillAnchor.World
        )

    @staticmethod
    def default() -> LiquidMetalParams:
        return LiquidMetalParams.chrome()

    def with_anchor(self, anchor: FillAnchor) -> LiquidMetalParams:
        var out = self.copy()
        out.anchor = anchor
        return out^

    @staticmethod
    def gold() -> LiquidMetalParams:
        var d = LiquidMetalParams.chrome()
        d.tint = rgb(0xF3C56B)
        d.light = rgb(0xFFF4DC)
        d.iridescence = 0.0
        return d^

    @staticmethod
    def rose() -> LiquidMetalParams:
        var d = LiquidMetalParams.chrome()
        d.tint = rgb(0xF2B7A2)
        d.light = rgb(0xFFF0EA)
        d.iridescence = 0.05
        return d^

    @staticmethod
    def gunmetal() -> LiquidMetalParams:
        var d = LiquidMetalParams.chrome()
        d.tint = rgb(0x8D949E)
        d.light = rgb(0xE8F0FF)
        d.contrast = 1.35
        d.iridescence = 0.12
        return d^


@fieldwise_init
struct PlasticParams(Copyable, ImplicitlyCopyable):
    var color: Rgb
    var roughness: Float32
    var dome: Float32
    var bevel: Float32
    var angle: Float32

    @staticmethod
    def glossy() -> PlasticParams:
        return PlasticParams(rgb(0xECE8DE), 0.15, 0.35, 6.0, -0.5)

    @staticmethod
    def default() -> PlasticParams:
        return PlasticParams.glossy()

    @staticmethod
    def matte() -> PlasticParams:
        var d = PlasticParams.glossy()
        d.color = rgb(0x2E3036)
        d.roughness = 0.8
        return d^

    @staticmethod
    def dished() -> PlasticParams:
        var d = PlasticParams.glossy()
        d.color = rgb(0xD8D2C4)
        d.roughness = 0.7
        d.dome = -0.45
        return d^


@fieldwise_init
struct MeshGradientParams(Copyable):
    var colors: Stops
    var points: List[F2]
    var drift: Float32
    var speed: Float32
    var sharpness: Float32
    var warp: Float32

    @staticmethod
    def dusk() -> MeshGradientParams:
        return MeshGradientParams(
            Stops.hex([0x2B1B5A, 0xFF6F91, 0xFFC46B, 0x6A4CFF, 0xFF9A5A]), _mesh_points(), 0.12, 0.25, 1.6, 0.35
        )

    @staticmethod
    def default() -> MeshGradientParams:
        return MeshGradientParams.dusk()

    @staticmethod
    def lagoon() -> MeshGradientParams:
        var d = MeshGradientParams.dusk()
        d.colors = Stops.hex([0x0B3D5C, 0x2EC4B6, 0xCBF3F0, 0x1B6CA8])
        return d^

    @staticmethod
    def orchid() -> MeshGradientParams:
        var d = MeshGradientParams.dusk()
        d.colors = Stops.hex([0xF9D5E5, 0xC06C84, 0x6C5B7B, 0xF8B195, 0x355C7D, 0xEEAC99])
        d.sharpness = 2.0
        return d^

    @staticmethod
    def graphite() -> MeshGradientParams:
        var d = MeshGradientParams.dusk()
        d.colors = Stops.hex([0x15171C, 0x3A3F4B, 0x8A93A3, 0x22262E])
        d.drift = 0.08
        d.warp = 0.2
        return d^


@fieldwise_init
struct DitherParams(Copyable):
    var pattern: DitherPattern
    var input: FillInput
    var colors: Stops
    var pixel: Float32
    var angle: Float32
    var scale: Float32
    var speed: Float32
    var bias: Float32
    var contrast: Float32

    @staticmethod
    def bayer() -> DitherParams:
        return DitherParams(
            DitherPattern.Bayer4, FillInput.Linear, Stops.hex([0x14161C, 0xE8E4D8]), 2.0, 0.6, 90.0, 0.2, 0.0, 1.0
        )

    @staticmethod
    def default() -> DitherParams:
        return DitherParams.bayer()

    @staticmethod
    def handheld() -> DitherParams:
        var d = DitherParams.bayer()
        d.pattern = DitherPattern.Bayer8
        d.input = FillInput.Noise
        d.colors = Stops.hex([0x0F380F, 0x306230, 0x8BAC0F, 0x9BBC0F])
        d.pixel = 3.0
        return d^

    @staticmethod
    def grain() -> DitherParams:
        var d = DitherParams.bayer()
        d.pattern = DitherPattern.BlueNoise
        d.input = FillInput.Radial
        d.colors = Stops.hex([0x1B1530, 0xFFD7A8])
        d.pixel = 1.0
        return d^

    @staticmethod
    def backdrop() -> DitherParams:
        var d = DitherParams.bayer()
        d.input = FillInput.Backdrop
        d.colors = Stops.hex([0x101418, 0xF2EFE6])
        d.pixel = 2.0
        d.contrast = 1.35
        d.bias = -0.1
        return d^


@fieldwise_init
struct GrainGradientParams(Copyable):
    var kind: GradientKind
    var colors: Stops
    var angle: Float32
    var center: F2
    var amount: Float32
    var size: Float32
    var mono: Bool
    var fps: Float32

    @staticmethod
    def ember() -> GrainGradientParams:
        return GrainGradientParams(
            GradientKind.Linear, Stops.hex([0x1A0B2E, 0xC2185B, 0xFF8A3D, 0xFFE1A8]), 1.2, F2(0.5, 0.5), 0.4, 0.5, True, 12.0
        )

    @staticmethod
    def default() -> GrainGradientParams:
        return GrainGradientParams.ember()

    @staticmethod
    def halo() -> GrainGradientParams:
        var d = GrainGradientParams.ember()
        d.kind = GradientKind.Radial
        d.colors = Stops.hex([0xE9F1FF, 0x7AA2FF, 0x2A2F7A, 0x0B0D1F])
        d.center = F2(0.5, 0.35)
        return d^

    @staticmethod
    def sweep() -> GrainGradientParams:
        var d = GrainGradientParams.ember()
        d.kind = GradientKind.Conic
        d.colors = Stops.hex([0x00C2A8, 0x3A86FF, 0x8338EC, 0xFF006E, 0xFFBE0B])
        d.angle = -1.57
        d.mono = False
        return d^


@fieldwise_init
struct FlutedGlassParams(Copyable, ImplicitlyCopyable):
    var rib: Float32
    var angle: Float32
    var refraction: Float32
    var frost: Float32
    var dispersion: Float32
    var highlight: Float32
    var tint: Rgb
    var tint_amount: Float32

    @staticmethod
    def reeded() -> FlutedGlassParams:
        return FlutedGlassParams(14.0, 0.0, 9.0, 0.0, 0.15, 0.5, rgb(0xFFFFFF), 0.0)

    @staticmethod
    def default() -> FlutedGlassParams:
        return FlutedGlassParams.reeded()

    @staticmethod
    def fine() -> FlutedGlassParams:
        var d = FlutedGlassParams.reeded()
        d.rib = 6.0
        d.refraction = 5.0
        return d^

    @staticmethod
    def frosted() -> FlutedGlassParams:
        var d = FlutedGlassParams.reeded()
        d.frost = 0.6
        return d^

    @staticmethod
    def wide() -> FlutedGlassParams:
        var d = FlutedGlassParams.reeded()
        d.rib = 32.0
        d.refraction = 18.0
        d.dispersion = 0.25
        return d^


@fieldwise_init
struct MetaballParams(Copyable):
    var colors: Stops
    var base: Rgb
    var count: UInt32
    var size: Float32
    var speed: Float32
    var gloss: Float32

    @staticmethod
    def lava() -> MetaballParams:
        return MetaballParams(Stops.hex([0xFF5E3A, 0xFF9A3C, 0xFF2D6F]), rgb(0x1A0F1F), 6, 0.2, 0.4, 0.5)

    @staticmethod
    def default() -> MetaballParams:
        return MetaballParams.lava()

    @staticmethod
    def mint() -> MetaballParams:
        var d = MetaballParams.lava()
        d.colors = Stops.hex([0x7CF2C4, 0x37D0E8, 0xB8F36B])
        d.base = rgb(0x0D1B1E)
        return d^


@fieldwise_init
struct SwirlParams(Copyable):
    var colors: Stops
    var scale: Float32
    var speed: Float32
    var twist: Float32
    var warp: Float32

    @staticmethod
    def ink() -> SwirlParams:
        return SwirlParams(Stops.hex([0x0B1026, 0x3B2C85, 0x2FB3C9, 0xF2F6FF]), 140.0, 0.2, 0.6, 1.0)

    @staticmethod
    def default() -> SwirlParams:
        return SwirlParams.ink()

    @staticmethod
    def marble() -> SwirlParams:
        var d = SwirlParams.ink()
        d.colors = Stops.hex([0xF4F1EA, 0xC9C2B4, 0x6F6A61, 0xF4F1EA])
        d.scale = 90.0
        d.twist = 0.3
        d.warp = 1.6
        return d^


@fieldwise_init
struct VoronoiParams(Copyable):
    var colors: Stops
    var edge_color: Rgb
    var scale: Float32
    var speed: Float32
    var edge: Float32
    var depth: Float32

    @staticmethod
    def cells() -> VoronoiParams:
        return VoronoiParams(Stops.hex([0x1F2A44, 0x2C3E66, 0x3D5A8A, 0x5577B0]), rgb(0x0B0F1A), 36.0, 0.25, 1.5, 0.4)

    @staticmethod
    def default() -> VoronoiParams:
        return VoronoiParams.cells()

    @staticmethod
    def stained() -> VoronoiParams:
        var d = VoronoiParams.cells()
        d.colors = Stops.hex([0xD7263D, 0xF46036, 0x2E294E, 0x1B998B, 0xC5D86D])
        d.edge_color = rgb(0x111111)
        d.scale = 20.0
        d.edge = 2.0
        d.depth = 0.25
        return d^


@fieldwise_init
struct WaveParams(Copyable):
    var colors: Stops
    var amplitude: Float32
    var frequency: Float32
    var speed: Float32
    var angle: Float32
    var softness: Float32

    @staticmethod
    def sea() -> WaveParams:
        return WaveParams(Stops.hex([0xBFE7FF, 0x5FB3E8, 0x2A7BBF, 0x154A85, 0x0A2649]), 0.05, 1.6, 0.4, 0.0, 0.006)

    @staticmethod
    def default() -> WaveParams:
        return WaveParams.sea()

    @staticmethod
    def dunes() -> WaveParams:
        var d = WaveParams.sea()
        d.colors = Stops.hex([0xFDE6C4, 0xF4B77C, 0xE08A4F, 0xB35A3A, 0x6E3226])
        d.amplitude = 0.07
        d.frequency = 1.1
        d.speed = 0.15
        return d^


@fieldwise_init
struct HalftoneParams(Copyable, ImplicitlyCopyable):
    var input: FillInput
    var ink: Rgb
    var base: Rgb
    var cell: Float32
    var angle: Float32
    var ramp_angle: Float32
    var scale: Float32
    var speed: Float32
    var bias: Float32
    var contrast: Float32

    @staticmethod
    def print_() -> HalftoneParams:
        return HalftoneParams(
            FillInput.Radial, rgb(0x1B1B1F), rgb(0xF1ECE1), 6.0, 0.785, 0.6, 90.0, 0.2, 0.0, 1.0
        )

    @staticmethod
    def default() -> HalftoneParams:
        return HalftoneParams.print_()

    @staticmethod
    def backdrop() -> HalftoneParams:
        var d = HalftoneParams.print_()
        d.input = FillInput.Backdrop
        d.cell = 4.0
        return d^
