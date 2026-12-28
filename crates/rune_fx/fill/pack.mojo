# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/fill/pack.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# GPU instance and per-frame table packing for fill styles.
#
# Deviations: `impl FillParams { pack, tables }` are free functions `fill_pack` and `fill_tables`
# (Mojo methods must live in the struct's module). `oklab` returns a `SIMD[f32, 4]` with lane 3 unused.
# `fill_tables` takes the blue-noise offset as `mut Optional[UInt32]` (Rust `&mut Option<u32>`).

from std.math import cbrt, isfinite
from rune_fx.lib import Rgb, fin, clampf
from rune_fx.fill.mod import FillInput, FillParams, FillAnchor, DitherPattern, GradientKind, FillStyle, Stops
from rune_fx.pack import InstRaw, CALM_T
from rune_fx.cpu.mod import BLUE_N, blue_noise, fold_t, mesh_points, metaballs
from rune_motion.value import Rect

comptime F2 = SIMD[DType.float32, 2]
comptime F4 = SIMD[DType.float32, 4]


def oklab(c: Rgb) -> SIMD[DType.float32, 4]:
    """Linear sRGB to OKLab. Lanes 0..2 are (L, a, b); lane 3 is 0."""
    var r = fin(c.r, 0.0)
    var g = fin(c.g, 0.0)
    var b = fin(c.b, 0.0)
    var l = fin(0.412221460 * r + 0.536332550 * g + 0.051445995 * b, 0.0)
    var m = fin(0.211903500 * r + 0.680699500 * g + 0.107396960 * b, 0.0)
    var s = fin(0.088302460 * r + 0.281718850 * g + 0.629978700 * b, 0.0)
    var lc = cbrt(max(l, 0.0))
    var mc = cbrt(max(m, 0.0))
    var sc = cbrt(max(s, 0.0))
    return F4(
        0.210454260 * lc + 0.793617800 * mc - 0.004072047 * sc,
        1.977998500 * lc - 2.428592200 * mc + 0.450593700 * sc,
        0.025904037 * lc + 0.782771770 * mc - 0.808675770 * sc,
        0.0,
    )


def fill_pack(p: FillParams, mut i: InstRaw, rm: Bool, time: Float32) -> Optional[Rect]:
    """Pack into `i` (kind is `KIND_FILL`); None when the fill draws nothing."""
    var r = Rect(i.rect[0], i.rect[1], i.rect[2], i.rect[3])
    if p.draws_nothing(r):
        return Optional[Rect]()
    # Looping styles settle on one pose under reduced motion, and fold large times to keep f32 precision.
    i.t[0] = CALM_T if rm else fold_t(time)
    i.t[2] = Float32(p.style.index())
    i.aux = F4(max(fin(p.border, 0.0), 0.0), clampf(fin(p.intensity, 0.0), 0.0, 1.0), 0.0, 0.0)
    match p.style:
        case FillStyle.LiquidMetal(s):
            i.c0 = s.tint.v4()
            i.c1 = s.light.v4()
            i.p0 = F4(max(fin(s.flow, 0.0), 0.0), max(fin(s.scale, 100.0), 1.0), fin(s.speed, 0.0), max(fin(s.bevel, 0.0), 0.0))
            i.p1 = F4(fin(s.dome, 0.0), fin(s.angle, 0.0), max(fin(s.iridescence, 0.0), 0.0), max(fin(s.contrast, 1.0), 0.1))
            i.p2 = F4(Float32(1.0) if s.anchor == FillAnchor.Element else Float32(0.0), 0.0, 0.0, 0.0)
        case FillStyle.MeshGradient(s):
            i.p0 = F4(fin(s.drift, 0.0), fin(s.speed, 0.0), clampf(fin(s.sharpness, 1.6), 0.1, 8.0), fin(s.warp, 0.0))
        case FillStyle.Dither(s):
            var pat: Float32
            match s.pattern:
                case DitherPattern.Bayer2:
                    pat = 1.0
                case DitherPattern.Bayer4:
                    pat = 2.0
                case DitherPattern.Bayer8:
                    pat = 3.0
                case DitherPattern.BlueNoise:
                    pat = 4.0
                case _:
                    pat = 5.0
            i.p0 = F4(pat, s.input.code(), max(fin(s.pixel, 2.0), 0.25), fin(s.angle, 0.0))
            i.p1 = F4(max(fin(s.scale, 90.0), 1.0), fin(s.speed, 0.0), fin(s.bias, 0.0), fin(s.contrast, 1.0))
        case FillStyle.GrainGradient(s):
            var kind: Float32
            match s.kind:
                case GradientKind.Linear:
                    kind = 0.0
                case GradientKind.Radial:
                    kind = 1.0
                case _:
                    kind = 2.0
            i.p0 = F4(kind, fin(s.angle, 0.0), fin(s.center[0], 0.5), fin(s.center[1], 0.5))
            var fps_lane: Float32 = Float32(0.0) if rm else fin(s.fps, 0.0)
            i.p1 = F4(fin(s.amount, 0.0), max(fin(s.size, 0.5), 0.25), Float32(1.0) if s.mono else Float32(0.0), fps_lane)
        case FillStyle.FlutedGlass(s):
            i.c0 = s.tint.v4()
            i.p0 = F4(max(fin(s.rib, 14.0), 1.0), fin(s.angle, 0.0), fin(s.refraction, 0.0), fin(s.frost, 0.0))
            i.p1 = F4(fin(s.dispersion, 0.0), fin(s.highlight, 0.0), fin(s.tint_amount, 0.0), 0.0)
        case FillStyle.Metaballs(s):
            i.c0 = s.base.v4()
            i.p0 = F4(Float32(min(max(s.count, 1), 8)), fin(s.size, 0.2), fin(s.speed, 0.0), fin(s.gloss, 0.0))
        case FillStyle.Swirl(s):
            i.p0 = F4(max(fin(s.scale, 140.0), 1.0), fin(s.speed, 0.0), fin(s.twist, 0.0), fin(s.warp, 0.0))
        case FillStyle.Voronoi(s):
            i.c0 = s.edge_color.v4()
            i.p0 = F4(max(fin(s.scale, 36.0), 2.0), fin(s.speed, 0.0), fin(s.edge, 0.0), fin(s.depth, 0.0))
        case FillStyle.Waves(s):
            i.p0 = F4(fin(s.amplitude, 0.0), fin(s.frequency, 1.6), fin(s.speed, 0.0), fin(s.angle, 0.0))
            i.p1 = F4(fin(s.softness, 0.006), 0.0, 0.0, 0.0)
        case FillStyle.Halftone(s):
            i.c0 = s.ink.v4()
            i.c1 = s.base.v4()
            i.p0 = F4(0.0, s.input.code(), max(fin(s.cell, 6.0), 1.0), fin(s.ramp_angle, 0.0))
            i.p1 = F4(max(fin(s.scale, 90.0), 1.0), fin(s.speed, 0.0), fin(s.bias, 0.0), fin(s.contrast, 1.0))
            i.p2 = F4(fin(s.angle, 0.0), 0.0, 0.0, 0.0)
        case FillStyle.Plastic(s):
            i.c0 = s.color.v4()
            i.p0 = F4(clampf(fin(s.roughness, 0.15), 0.0, 1.0), fin(s.dome, 0.0), max(fin(s.bevel, 0.0), 0.0), fin(s.angle, 0.0))
    return Optional[Rect](r.inflate(1.0))


def _stops(mut data: List[F4], colors: Stops, pts: List[F2], has_pts: Bool) -> Tuple[Float32, Float32]:
    """Colour stops (linear, then OKLab; mesh points ride in `w`). Returns (first index, stop count)."""
    var first = Float32(len(data))
    var n = colors.len()
    var cs = colors.as_slice()
    for k in range(n):
        var px: Float32 = 0.0
        var py: Float32 = 0.0
        if has_pts and k < len(pts):
            px = fin(pts[k][0], 0.0)
            py = fin(pts[k][1], 0.0)
        var c = cs[k]
        var lab = oklab(c)
        data.append(F4(fin(c.r, 0.0), fin(c.g, 0.0), fin(c.b, 0.0), px))
        data.append(F4(lab[0], lab[1], lab[2], py))
    return (first, Float32(n))


def fill_tables(
    p: FillParams,
    mut i: InstRaw,
    rect: Rect,
    t: Float32,
    seed: UInt32,
    mut data: List[F4],
    mut blue_noise_offset: Optional[UInt32],
):
    """Per-frame tables: colour stops, metaball paths and the blue-noise tile. `xf` = (stops offset,
    stop count, extra offset, extra count)."""
    var first: Float32 = 0.0
    var n: Float32 = 0.0
    var handled = True
    match p.style:
        case FillStyle.MeshGradient(s):
            var pts = mesh_points(s, t, seed)
            var res = _stops(data, s.colors, pts, True)
            first = res[0]
            n = res[1]
        case FillStyle.Dither(s):
            var res = _stops(data, s.colors, List[F2](), False)
            first = res[0]
            n = res[1]
        case FillStyle.GrainGradient(s):
            var res = _stops(data, s.colors, List[F2](), False)
            first = res[0]
            n = res[1]
        case FillStyle.Metaballs(s):
            var res = _stops(data, s.colors, List[F2](), False)
            first = res[0]
            n = res[1]
        case FillStyle.Swirl(s):
            var res = _stops(data, s.colors, List[F2](), False)
            first = res[0]
            n = res[1]
        case FillStyle.Voronoi(s):
            var res = _stops(data, s.colors, List[F2](), False)
            first = res[0]
            n = res[1]
        case FillStyle.Waves(s):
            var res = _stops(data, s.colors, List[F2](), False)
            first = res[0]
            n = res[1]
        case _:
            # Glass leaves `xf` to `blur_backdrop`, which marks the frost pyramid there.
            handled = False
    if not handled:
        return
    i.xf = F4(first, n, 0.0, 0.0)
    var is_blue = False
    var is_meta = False
    var meta_count: Int = 0
    match p.style:
        case FillStyle.Dither(s):
            is_blue = s.pattern == DitherPattern.BlueNoise
        case FillStyle.Metaballs(s):
            is_meta = True
            meta_count = min(max(Int(s.count), 1), 8)
        case _:
            pass
    if is_blue:
        if not blue_noise_offset.__bool__():
            var start = UInt32(len(data))
            var tile = blue_noise()
            for k in range(len(tile)):
                data.append(tile[k])
            blue_noise_offset = Optional[UInt32](start)
        i.xf[2] = Float32(blue_noise_offset.value())
        i.xf[3] = Float32(BLUE_N)
    elif is_meta:
        i.xf[2] = Float32(len(data))
        i.xf[3] = Float32(meta_count)
        match p.style:
            case FillStyle.Metaballs(s):
                metaballs(s, rect, t, seed, data)
            case _:
                pass
