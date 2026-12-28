# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/generate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# One bounded decoder shared by proptest, corpus generation and CLI replay.
# Each 32-byte record shrinks independently; deleting records deletes primitives.

from rune_libm.libm_trig import sinf, cosf
from rune_libm.libm_bits import floorf
from rune_ref.lib import Atlas, NO_CLIP, Primitive, Scene


comptime _TAU: Float32 = 6.2831855
comptime _FRAC_PI_2: Float32 = 1.5707964


def _f(x: UInt8) -> Float32:
    return Float32(Int(x))


def _as_u32(x: Float32) -> UInt32:
    """Rust `f32 as u32`: saturating, NaN and negatives to 0."""
    if not (x > 0.0):
        return 0
    if x >= 4294967295.0:
        return UInt32(4294967295)
    return UInt32(Int(x))


def _eq4(a: SIMD[DType.float32, 4], b: SIMD[DType.float32, 4]) -> Bool:
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]


def _color(b: List[UInt8], start: Int, a: Float32) -> SIMD[DType.float32, 4]:
    return SIMD[DType.float32, 4](
        _f(b[start]) / 255.0 * a,
        _f(b[start + 1]) / 255.0 * a,
        _f(b[start + 2]) / 255.0 * a,
        a,
    )


def scene(records: List[List[UInt8]]) -> Scene:
    """Decode up to 32 records (each 32 bytes) into a 64x64 scene."""
    var primitives = List[Primitive]()
    var atlas_data = List[UInt8](capacity=1024)
    for n in range(1024):
        atlas_data.append(UInt8((n * 73 + n // 32 * 19) % 256))
    var atlas = Atlas(32, 32, atlas_data^)
    var count = min(len(records), 32)
    for index in range(count):
        ref b = records[index]
        var a = _f(b[9]) / 255.0
        var kind = Float32(Int(b[0] % 5))
        var p = Primitive(
            UInt32(index + 1),
            String("generated/") + String(index),
            SIMD[DType.float32, 4](
                _f(b[1]) / 4.0 - 8.0,
                _f(b[2]) / 4.0 - 8.0,
                1.0 + _f(b[3] % 128) / 4.0,
                1.0 + _f(b[4] % 128) / 4.0,
            ),
            SIMD[DType.float32, 4](
                _f(b[20]) / 8.0, _f(b[21]) / 8.0, _f(b[22]) / 8.0, _f(b[23]) / 8.0
            ),
            _color(b, 6, a),
            _color(b, 10, a),
            SIMD[DType.float32, 4](
                _f(b[13]) / 32.0, kind, _f(b[14]) / 32.0, 0.7 + _f(b[15]) / 255.0
            ),
            SIMD[DType.float32, 4](0.0),
            NO_CLIP(),
            SIMD[DType.float32, 4](0.0),
            None,
            None,
            None,
        )
        if (b[16] & 1) != 0:
            p.clip = SIMD[DType.float32, 4](
                _f(b[17]) / 8.0,
                _f(b[18]) / 8.0,
                32.0 + _f(b[19]) / 8.0,
                32.0 + _f(b[24]) / 8.0,
            )
            p.fade = SIMD[DType.float32, 4](
                _f(b[25] % 32) / 4.0,
                _f(b[26] % 32) / 4.0,
                _f(b[27] % 32) / 4.0,
                _f(b[28] % 32) / 4.0,
            )
        var k = Int(kind)
        if k == 1:
            p.radii = SIMD[DType.float32, 4](p.radii[0])
        elif k == 2:
            # Atlas glyphs carry neither corner radii nor outline/LCD flags and read page 0.
            p.radii = SIMD[DType.float32, 4](0.0)
            # params[0] turns a glyph. At arbitrary angles a rotated edge can pass within
            # the rasterizer's sub-pixel precision of a pixel centre, where it and the
            # oracle's inside test may disagree by a whole pixel. Quarter turns have their
            # own test.
            p.params[0] = 0.0
            p.params[2] = 0.0
            # Guard texels keep all textureLoad taps defined on every backend.
            p.uv = SIMD[DType.float32, 4](1.0, 1.0, 0.0, 0.0)
            p.rect[2] = 1.0 + _f(b[3] % 24)
            p.rect[3] = 1.0 + _f(b[4] % 24)
            if (b[16] & 2) != 0:
                p.uv[2] = p.rect[2]
                p.uv[3] = p.rect[3]
                var scale = 0.5 + _f(b[29] % 8) / 4.0
                p.rect[2] *= scale
                p.rect[3] *= scale
        elif k == 3:
            p.uv = SIMD[DType.float32, 4](
                _f(b[30]) / 32.0 - 4.0, _f(b[31]) / 32.0 - 4.0, 0.0, 0.0
            )
        elif k == 4:
            # Kinds 2 and 3 are the only other readers of bytes 29..32.
            p.uv = _color(b, 29, a)
        primitives.append(p^)
    return Scene(64, 64, SIMD[DType.float32, 4](0.025, 0.04, 0.06, 1.0), primitives^, atlas^)


def seeded(seed: UInt64, count: Int) -> Scene:
    """Stable SplitMix64 corpus, independent of proptest's evolving RNG algorithm."""
    var state = seed
    var records = List[List[UInt8]]()
    for _ in range(min(count, 32)):
        var rec = List[UInt8](capacity=32)
        for _ in range(32):
            state = state + 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) * 0x94D049BB133111EB
            rec.append(UInt8((z ^ (z >> 31)) & UInt64(0xFF)))
        records.append(rec^)
    return scene(records)


def dashed(seed: UInt64, count: Int) -> Scene:
    """`seeded`, with every primitive redrawn as a dashed border ring (kind 10). A separate
    corpus, so adding the kind left the canonical hashes of `seeded` alone."""
    var out = seeded(seed, count)
    for i in range(len(out.primitives)):
        var p = out.primitives[i].copy()
        # Rust closure `b` captures only `radii` and `rect`, which this pass never reassigns.
        var bvals = List[UInt32]()
        for n in range(4):
            bvals.append(_as_u32(p.radii[n] * 8.0 + p.rect[n] * 4.0))
        var bw = 0.5 + Float32(Int(bvals[0] % 8)) * 0.25
        p.params = SIMD[DType.float32, 4](
            bw, 10.0, p.params[2] if Int(bvals[1] % 4) == 0 else 0.0, 1.0
        )
        var dash = 1.0 + Float32(Int(bvals[2] % 24)) * 0.5
        var gap = 1.0 + Float32(Int(bvals[3] % 16)) * 0.5
        # Avoid exact half-integer `total / nominal`, where a 1-ULP GPU reciprocal division
        # can flip `floor(total / nominal + 0.5)` by a whole dash period.
        var h = bw * 0.5
        var m = min(p.rect[2] * 0.5, p.rect[3] * 0.5)
        var rc = SIMD[DType.float32, 4](0.0)
        for j in range(4):
            rc[j] = max(min(abs(p.radii[j]), m) - h, 0.0)
        var total = (
            max(p.rect[2] - bw - rc[0] - rc[1], 0.0)
            + max(p.rect[3] - bw - rc[1] - rc[2], 0.0)
            + max(p.rect[2] - bw - rc[2] - rc[3], 0.0)
            + max(p.rect[3] - bw - rc[3] - rc[0], 0.0)
        )
        var arc = Float32(0.0)
        for j in range(4):
            arc += rc[j] * _FRAC_PI_2
        total += arc
        var periods = total / (dash + gap)
        if abs(periods - floorf(periods) - 0.5) < 1e-3:
            gap += 0.25
        p.uv = SIMD[DType.float32, 4](dash, gap, Float32(Int(bvals[1] % 32)) * 0.75 - 6.0, 0.0)
        if bvals[0] % 3 == 0:
            p.border = p.fill
        out.primitives[i] = p^
    return out^


def radial(seed: UInt64, count: Int) -> Scene:
    """`seeded`, with every primitive redrawn as a radial or angled linear gradient (kind 11),
    including multi-stop open band edges (`+ 2.0` on `t0` / `t1`)."""
    var sc = seeded(seed, count)
    var out = List[Primitive]()
    for i in range(len(sc.primitives)):
        var p = sc.primitives[i].copy()
        var bvals = List[UInt32]()
        for n in range(4):
            bvals.append(_as_u32(p.radii[n] * 8.0 + p.rect[n] * 4.0))
        var t0 = Float32(Int(bvals[0] % 4)) * 0.1
        var t1 = min(t0 + 0.35 + Float32(Int(bvals[1] % 6)) * 0.1, 1.0)
        var soft = p.params[2] if Int(bvals[1] % 4) == 0 else Float32(0.0)
        if bvals[0] % 4 == 0:
            var angle = Float32(Int(bvals[2] % 16)) * (_TAU / 16.0)
            var dx = sinf(angle)
            var dy = -cosf(angle)
            var span = max(abs(dx) * p.rect[2] + abs(dy) * p.rect[3], 1.0)
            p.uv = SIMD[DType.float32, 4](dx / span, dy / span, 0.0, 0.0)
        else:
            var cx = (0.2 + Float32(Int(bvals[2] % 7)) * 0.1) * p.rect[2]
            var cy = (0.2 + Float32(Int(bvals[3] % 7)) * 0.1) * p.rect[3]
            var rx = max(4.0 + Float32(Int(bvals[0] % 24)), 1.0)
            var ry: Float32
            if bvals[1] % 2 == 0:
                ry = rx
            else:
                ry = max(4.0 + Float32(Int(bvals[1] % 24)), 1.0)
            p.uv = SIMD[DType.float32, 4](cx, cy, rx, ry)
        if bvals[2] % 2 == 0:
            var t_mid = 0.5 * (t0 + t1)
            var mid = SIMD[DType.float32, 4](
                0.5 * (p.fill[0] + p.border[0]),
                0.5 * (p.fill[1] + p.border[1]),
                0.5 * (p.fill[2] + p.border[2]),
                0.5 * (p.fill[3] + p.border[3]),
            )
            var inner = p.copy()
            inner.border = mid
            inner.params = SIMD[DType.float32, 4](t0, 11.0, soft, t_mid + 2.0)
            out.append(inner^)
            p.fill = mid
            p.params = SIMD[DType.float32, 4](t_mid + 2.0, 11.0, soft, t1)
            out.append(p^)
        else:
            p.params = SIMD[DType.float32, 4](t0, 11.0, soft, t1)
            out.append(p^)
    sc.primitives = out^
    return sc^


def translate(mut scene: Scene, x: Float32, y: Float32):
    for i in range(len(scene.primitives)):
        var p = scene.primitives[i].copy()
        p.rect[0] += x
        p.rect[1] += y
        if not _eq4(p.clip, NO_CLIP()):
            p.clip[0] += x
            p.clip[2] += x
            p.clip[1] += y
            p.clip[3] += y
        if p.fade_origin:
            var o = p.fade_origin.value()
            if not _eq4(o, NO_CLIP()):
                o[0] += x
                o[2] += x
                o[1] += y
                o[3] += y
                p.fade_origin = o
        if p.turn:
            var t = p.turn.value()
            t[1] += x
            t[2] += y
            p.turn = t
        var kind = Int(p.params[1])
        if kind == 5:
            p.radii[0] += x
            p.radii[1] += y
            p.radii[2] += x
            p.radii[3] += y
        elif kind == 6:
            p.radii[0] += x
            p.radii[1] += y
            p.radii[2] += x
            p.radii[3] += y
            p.uv[0] += x
            p.uv[1] += y
        elif kind == 8 and p.params[3] == 0.0 and p.radii[3] > 0.0:
            p.radii[0] += x
            p.radii[1] += y
        scene.primitives[i] = p^
