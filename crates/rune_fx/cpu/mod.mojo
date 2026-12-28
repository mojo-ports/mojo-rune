# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/cpu.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Per-frame CPU tables: anything that is a 1D function of (time, seed) or a particle list is
# evaluated here once per frame instead of once per pixel (bolt paths, forks, embers, sparkles,
# aurora curtains). Same integer hashes as common.wgsl, so CPU and GPU noise agree.
#
# PARTIAL PORT (111.6). Ported: pcg, hu, GnoiseCell, gnoise, EMBER_DRAG, embers, SPARKLE_*, sparkles,
# AURORA_SAMPLES, aurora, fold_t, mesh_points, metaballs, BLUE_N, blue_noise.
# Lightning (111.17, ported in run 3) lives in cpu/lightning.mojo: LightningScratch, arc_reach,
# electric_with_scratch (import them from rune_fx.cpu.lightning; no re-export here). The Rust
# `electric` test wrapper is not ported. Upstream `blue_noise` caches in a OnceLock; this
# port recomputes the tile per call (no statics or threads in Mojo 1.3).
# Deviation: `data: &mut Vec<[f32; 4]>` is `mut data: List[F4]`, and each `(f32, f32)` return is a
# Tuple.

from std.math import cos, exp, floor, isfinite, sin
from rune_fx.lib import PI32, TAU32, fin, clampf
from rune_fx.params import FireParams, SparkleParams, AuroraParams
from rune_fx.fill.styles import MetaballParams, MeshGradientParams
from rune_motion.value import Rect

comptime F4 = SIMD[DType.float32, 4]
def _u(x: Int32) -> UInt32:
    """Two's-complement reinterpretation of an i32 as u32 (Rust `as u32`)."""
    return UInt32(Int64(x) & 0xFFFFFFFF)


def pcg(v: UInt32) -> UInt32:
    var s = v * 747796405 + 2891336453
    var w = ((s >> ((s >> 28) + 4)) ^ s) * 277803737
    return (w >> 22) ^ w


def hu(a: UInt32, b: UInt32) -> UInt32:
    """Hash of two words (`cpu::hu`)."""
    return pcg(a ^ pcg(b + 0x9E3779B9))


def u01(n: UInt32) -> Float32:
    return Float32(pcg(n) >> 8) * (1.0 / 16777216.0)


def hcell_seeded(cx: Int32, cy: Int32, seed_hash: UInt32) -> Float32:
    var inner = pcg(_u(cy) ^ seed_hash)
    return Float32(pcg(_u(cx) ^ inner) >> 8) * (1.0 / 16777216.0)


def grad_seeded(cx: Int32, cy: Int32, seed_hash: UInt32) -> Tuple[Float32, Float32]:
    var a = hcell_seeded(cx, cy, seed_hash) * TAU32
    return (cos(a), sin(a))


def fade(f: Float32) -> Float32:
    return f * f * f * (f * (f * 6.0 - 15.0) + 10.0)


def cell_x(ix: Int32, per: Int32) -> Tuple[Int32, Int32]:
    if per > 0:
        var a = ix % per
        if a < 0:
            a += per
        return (a, (a + 1) % per)
    return (ix, ix + 1)


@fieldwise_init
struct CachedCell(Copyable, ImplicitlyCopyable):
    var x0: Int32
    var x1: Int32
    var iy: Int32
    var g00: Tuple[Float32, Float32]
    var g10: Tuple[Float32, Float32]
    var g01: Tuple[Float32, Float32]
    var g11: Tuple[Float32, Float32]


def interp_cell(cell: CachedCell, fx: Float32, fy: Float32) -> Float32:
    var a = cell.g00[0] * fx + cell.g00[1] * fy
    var b = cell.g10[0] * (fx - 1.0) + cell.g10[1] * fy
    var c = cell.g01[0] * fx + cell.g01[1] * (fy - 1.0)
    var d = cell.g11[0] * (fx - 1.0) + cell.g11[1] * (fy - 1.0)
    var ux = fade(fx)
    var uy = fade(fy)
    var ab = a + (b - a) * ux
    var cd = c + (d - c) * ux
    return (ab + (cd - ab) * uy) * 1.4142135623730951


@fieldwise_init
struct GnoiseCell(Copyable, ImplicitlyCopyable):
    """Gradient-noise evaluator with a one-cell cache (`cpu::GnoiseCell`)."""

    var seed_hash: UInt32
    var has_cache: Bool
    var cached: CachedCell

    @staticmethod
    def new(seed: UInt32) -> GnoiseCell:
        var z = Tuple[Float32, Float32](Float32(0.0), Float32(0.0))
        var dummy = CachedCell(Int32(0), Int32(0), Int32(0), z, z, z, z)
        return GnoiseCell(pcg(seed), False, dummy)

    def _resolve(self, cx: Int32, cy: Int32) -> Tuple[Float32, Float32]:
        """Corner gradient, reusing the cache when it has the same corner."""
        if self.has_cache:
            var old = self.cached
            if cy == old.iy:
                if cx == old.x0:
                    return old.g00
                if cx == old.x1:
                    return old.g10
            elif cy == old.iy + 1:
                if cx == old.x0:
                    return old.g01
                if cx == old.x1:
                    return old.g11
        return grad_seeded(cx, cy, self.seed_hash)

    def sample(mut self, x: Float32, y: Float32, per: Int32) -> Float32:
        if not (isfinite(x) and isfinite(y)):
            return 0.0
        var flx = floor(x)
        var fly = floor(y)
        var ix = Int32(Int(flx))
        var iy = Int32(Int(fly))
        var fx = x - flx
        var fy = y - fly
        var xs = cell_x(ix, per)
        var x0 = xs[0]
        var x1 = xs[1]
        if self.has_cache and self.cached.x0 == x0 and self.cached.x1 == x1 and self.cached.iy == iy:
            return interp_cell(self.cached, fx, fy)
        var iy1 = iy + 1
        var g00 = self._resolve(x0, iy)
        var g10 = g00 if x1 == x0 else self._resolve(x1, iy)
        var g01 = self._resolve(x0, iy1)
        var g11 = g01 if x1 == x0 else self._resolve(x1, iy1)
        var next = CachedCell(x0, x1, iy, g00, g10, g01, g11)
        self.cached = next
        self.has_cache = True
        return interp_cell(next, fx, fy)


def gnoise(x: Float32, y: Float32, per: Int32, seed: UInt32) -> Float32:
    var g = GnoiseCell.new(seed)
    return g.sample(x, y, per)


def push_samples(mut data: List[F4], v: List[Float32]):
    var i = 0
    while i < len(v):
        var q = F4(0.0)
        for k in range(4):
            if i + k < len(v):
                q[k] = v[i + k]
        data.append(q)
        i += 4


def ss(a: Float32, b: Float32, x: Float32) -> Float32:
    var t = clampf((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


comptime EMBER_DRAG: Float32 = 2.4


def embers(p: FireParams, rect: Rect, radius: Float32, t: Float32, seed: UInt32, mut data: List[F4]) -> Tuple[Float32, Float32]:
    var first = Float32(len(data))
    if not isfinite(t):
        return (first, 0.0)
    var count = 0
    var life0 = max(fin(p.ember_life, 0.1), 0.1)
    var rx = fin(rect.x, 0.0)
    var ry = fin(rect.y, 0.0)
    var rw = max(fin(rect.w, 0.0), 0.0)
    var rad = max(fin(radius, 0.0), 0.0)
    var height = fin(p.height, 0.0)
    var rise = fin(p.ember_rise, 0.0)
    var size0 = max(fin(p.ember_size, 0.0), 0.0)
    var k = EMBER_DRAG
    var n = min(Int(p.embers), 40)
    for e in range(n):
        var hk0 = hu(seed + 991, UInt32(e) * 7 + 3)
        var life = life0 * (0.6 + 0.8 * u01(hk0))
        if not isfinite(life) or life <= 0.0:
            continue
        var tau = t / life + u01(hk0 + 1)
        if not isfinite(tau):
            continue
        var kk = floor(tau)
        var a = tau - kk
        var hk = hu(hk0, _u(Int32(Int(kk))))
        var age = a * life
        var x0 = rx + rad * 0.6 + (rw - rad * 1.2) * u01(hk + 2)
        var y0 = ry - height * (0.1 + 0.45 * u01(hk + 3))
        var v0 = -rise * (1.0 + 0.8 * u01(hk + 4))
        var vt = -rise * 0.32
        var ek = exp(-k * age)
        var y = y0 + vt * age + (v0 - vt) * (1.0 - ek) / k
        var vy = vt + (v0 - vt) * ek
        var sway = 2.5 + 5.0 * u01(hk + 5)
        var fq = 3.0 + 4.0 * u01(hk + 6)
        var ph = TAU32 * u01(hk + 7)
        var drift = (u01(hk + 8) - 0.5) * 14.0
        var settle = exp(-age * 3.0)
        var grow = 1.0 - settle
        var arg = age * fq + ph
        var sn = sin(arg)
        var cs = cos(arg)
        var x = x0 + drift * age + sway * sn * grow
        var vx = drift + sway * (cs * fq * grow + sn * 3.0 * settle)
        var sz = size0 * (0.5 + 0.8 * u01(hk + 9)) * (1.0 - 0.4 * a)
        var attack = clampf(age / 0.05, 0.0, 1.0)
        var temp = exp(-age / (life * 0.42)) * (1.0 - a * a) * (0.8 + 0.3 * u01(hk + 10)) * attack
        if not isfinite(temp) or temp < 0.004:
            continue
        var k_shutter: Float32 = 0.6 / 60.0
        var q0 = F4(x, y, vx * k_shutter, vy * k_shutter)
        var q1 = F4(sz, temp, 0.0, 0.0)
        if not (isfinite(x) and isfinite(y) and isfinite(vx) and isfinite(vy) and isfinite(sz)):
            continue
        data.append(q0)
        data.append(q1)
        count += 1
    return (first, Float32(count))


comptime SPARKLE_STAGGER: Float32 = 0.16
comptime BURST_LIFE: Float32 = 0.55
comptime SPARKLE_MAX_SCALE: Float32 = 1.16 * 1.35


def star_scale(a: Float32) -> Float32:
    var x = min(a / 0.22, 1.0)
    var c: Float32 = 2.2
    var u = x - 1.0
    var u2 = u * u
    var back = 1.0 + (c + 1.0) * (u2 * u) + c * u2
    return back * (1.0 - ss(0.55, 1.0, a))


def sparkles(
    p: SparkleParams, rect: Rect, t: Float32, seed: UInt32, reduced: Bool, mut data: List[F4]
) -> Tuple[Float32, Float32]:
    var first = Float32(len(data))
    if not isfinite(t) or not isfinite(p.life) or p.life <= 0.0:
        return (first, 0.0)
    if p.burst.__bool__() and not isfinite(p.burst.value()):
        return (first, 0.0)
    var rx = fin(rect.x, 0.0)
    var ry = fin(rect.y, 0.0)
    var rw = max(fin(rect.w, 0.0), 0.0)
    var rh = max(fin(rect.h, 0.0), 0.0)
    var margin = fin(p.margin, 0.0)
    var size0 = max(fin(p.size, 0.0), 0.0)
    var count = 0
    var cx = rx + rw * 0.5
    var cy = ry + rh * 0.5
    var hw = rw * 0.5
    var hh = rh * 0.5
    var nk = min(Int(p.count), 64)
    for k in range(nk):
        var h0 = hu(seed + 313, UInt32(k) * 11 + 1)
        var hk: UInt32
        var age: Float32
        var life: Float32
        if p.burst.__bool__():
            var t0 = p.burst.value()
            life = p.life * BURST_LIFE * (0.7 + 0.6 * u01(h0))
            hk = h0
            age = t - t0 - SPARKLE_STAGGER * u01(h0 + 1)
        elif reduced:
            if u01(h0 + 9) > 0.6:
                continue
            hk = h0
            age = 0.5
            life = 1.0
        else:
            life = p.life * (0.7 + 0.6 * u01(h0))
            var cycle = life * (1.5 + 0.8 * u01(h0 + 2))
            if not isfinite(cycle) or cycle <= 0.0:
                continue
            var tau = t / cycle + u01(h0 + 1)
            if not isfinite(tau):
                continue
            var kk = floor(tau)
            hk = hu(h0, _u(Int32(Int(kk))))
            age = (tau - kk) * cycle
        if not isfinite(life) or life <= 0.0 or not isfinite(age) or age < 0.0 or age > life:
            continue
        var a = clampf(age / life, 0.0, 1.0)
        var th = TAU32 * u01(hk + 2)
        var dy = sin(th)
        var dx = cos(th)
        var edge = 1.0 / max(abs(dx) / max(hw, 1.0), abs(dy) / max(hh, 1.0))
        var out = margin * (0.15 + 0.85 * u01(hk + 3))
        if p.burst.__bool__() and not reduced:
            out *= 0.35 + 0.65 * (1.0 - exp(-age * 5.0))
        var pos_x = cx + dx * (edge + out)
        var pos_y = cy + dy * (edge + out)
        var v = u01(hk + 4)
        var size = size0 * (0.45 + 0.9 * v * v)
        var sc: Float32
        var env: Float32
        if reduced:
            sc = 1.0
            env = sin(PI32 * a) * 0.7
        else:
            var fq = 5.0 + 4.0 * u01(hk + 5)
            var tw = 0.5 + 0.5 * sin(TAU32 * fq * age + TAU32 * u01(hk + 6))
            sc = star_scale(a)
            env = 1.0 - 0.3 * tw * tw
        if not isfinite(sc * env) or sc * env < 0.01:
            continue
        var spin: Float32 = 0.0 if reduced else (u01(hk + 7) - 0.5) * 1.2 * age
        var ang = (u01(hk + 8) - 0.5) * 0.35 + spin
        var sa = sin(ang)
        var ca = cos(ang)
        var q0 = F4(pos_x, pos_y, size * sc, env)
        var q1 = F4(ca, sa, 0.0, 0.0)
        if not (isfinite(pos_x) and isfinite(pos_y) and isfinite(size * sc) and isfinite(env)):
            continue
        data.append(q0)
        data.append(q1)
        count += 1
    return (first, Float32(count))


comptime AURORA_SAMPLES: Int = 64


def aurora(p: AuroraParams, rect: Rect, t: Float32, seed: UInt32, mut data: List[F4]) -> Float32:
    var first = Float32(len(data))
    var tt: Float32 = 0.0
    if isfinite(t) and isfinite(p.speed):
        tt = fold_t(t * p.speed)
    var rx = fin(rect.x, 0.0)
    var rw = max(fin(rect.w, 0.0), 0.0)
    var scale = max(fin(p.scale, 1.0), 1.0)
    for k in range(3):
        var fk = Float32(k)
        var base_seed = seed + UInt32(k)
        var cells = List[GnoiseCell]()
        cells.append(GnoiseCell.new(base_seed))
        cells.append(GnoiseCell.new(base_seed + 131))
        cells.append(GnoiseCell.new(base_seed + 262))
        var tx = tt * (0.25 + 0.12 * fk)
        var py0 = fk * 3.1 + tt * 0.07
        var y0 = 0.3 + 0.2 * fk
        var ys = List[Float32]()
        var ws = List[Float32]()
        for i in range(AURORA_SAMPLES):
            var x = rx + rw * Float32(i) / Float32(AURORA_SAMPLES - 1)
            var qx = x / scale
            var s: Float32 = 0.0
            var amp: Float32 = 0.5
            var px = qx * 0.55 + tx
            var py = py0
            for c in range(3):
                s += amp * cells[c].sample(px, py, 0)
                var nx = 0.8 * px - 0.6 * py
                var ny = 0.6 * px + 0.8 * py
                px = nx * 2.02
                py = ny * 2.02
                amp *= 0.5
            var wv = s / 0.875
            ws.append(wv)
            ys.append(y0 + 0.22 * wv)
        push_samples(data, ys)
        push_samples(data, ws)
    return first


def fold_t(t: Float32) -> Float32:
    if not isfinite(t):
        return 0.0
    var x = Float64(t) * (1.0 / 1024.0)
    var u = x - floor(x)
    var r = (u * 1024.0) if u <= 0.5 else ((1.0 - u) * 1024.0)
    return Float32(r)


def mesh_points(p: MeshGradientParams, t: Float32, seed: UInt32) -> List[SIMD[DType.float32, 2]]:
    var tt = fold_t(t * p.speed * 0.5)
    var drift: Float32 = p.drift if isfinite(p.drift) else 0.0
    var out = List[SIMD[DType.float32, 2]]()
    for k in range(len(p.points)):
        var q = p.points[k]
        var s = seed + UInt32(k) * 31
        var x = tt + Float32(k) * 13.1
        var qx = fin(fin(q[0], 0.0) + drift * 1.4 * gnoise(x, 0.5, 0, s), 0.0)
        var qy = fin(fin(q[1], 0.0) + drift * 1.4 * gnoise(x, 7.5, 0, s + 97), 0.0)
        out.append(SIMD[DType.float32, 2](qx, qy))
    return out^


def metaballs(p: MetaballParams, rect: Rect, t: Float32, seed: UInt32, mut data: List[F4]):
    var n = clampf(Float32(p.count), 1.0, 8.0)
    var nn = Int(n)
    var rx = fin(rect.x, 0.0)
    var ry = fin(rect.y, 0.0)
    var rw = max(fin(rect.w, 0.0), 0.0)
    var rh = max(fin(rect.h, 0.0), 0.0)
    var short = min(rw, rh)
    var tt = fold_t(t * p.speed * 0.5)
    var size = max(fin(p.size, 0.0), 0.0)
    var colors = UInt32(p.colors.len())
    for k in range(nn):
        var h = hu(seed, UInt32(k + 1))
        var a = (Float32(k) + u01(h) * 0.6) / Float32(nn) * TAU32
        var sa = sin(a)
        var ca = cos(a)
        var base_x = 0.5 + 0.24 * ca
        var base_y = 0.5 + 0.24 * sa
        var x = tt + Float32(k) * 7.3
        var wx = gnoise(x, 1.5, 0, h) * 0.5
        var wy = gnoise(x, 4.5, 0, h + 5) * 0.5
        var r = fin(size * short * (0.7 + 0.6 * u01(h + 2)), 0.0)
        data.append(F4(fin(rx + rw * (base_x + wx), 0.0), fin(ry + rh * (base_y + wy), 0.0), r, Float32(UInt32(k) % colors)))


comptime BLUE_N: Int = 32


def _splat(mut energy: List[Float32], kern: List[Float32], i: Int, sign: Float32):
    var n = BLUE_N
    var ix = i % n
    var iy = i // n
    for y in range(n):
        for x in range(n):
            var k = ((y + n - iy) % n) * n + (x + n - ix) % n
            energy[y * n + x] += sign * kern[k]


def _tightest(on: List[Bool], energy: List[Float32]) -> Int:
    var best = -1
    for i in range(len(on)):
        if on[i]:
            if best < 0 or energy[i] > energy[best]:
                best = i
    return best


def _voidest(on: List[Bool], energy: List[Float32]) -> Int:
    var best = -1
    for i in range(len(on)):
        if not on[i]:
            if best < 0 or energy[i] < energy[best]:
                best = i
    return best


def blue_noise() -> List[F4]:
    """32x32 blue-noise rank tile as RGBA (`cpu::blue_noise`). Recomputed per call."""
    comptime N: Int = BLUE_N
    comptime M: Int = N * N
    var sigma: Float32 = 1.5
    var kern = List[Float32]()
    for y in range(N):
        for x in range(N):
            var dx = Float32(min(x, N - x))
            var dy = Float32(min(y, N - y))
            kern.append(exp(-(dx * dx + dy * dy) / (2.0 * sigma * sigma)))
    var on = List[Bool]()
    var energy = List[Float32]()
    for _ in range(M):
        on.append(False)
        energy.append(0.0)
    var ones = 0
    for i in range(M):
        if u01(hu(UInt32(i), 0xb10e)) < 0.1:
            on[i] = True
            ones += 1
    for i in range(M):
        if on[i]:
            _splat(energy, kern, i, 1.0)
    for _ in range(M):
        var c = _tightest(on, energy)
        on[c] = False
        _splat(energy, kern, c, -1.0)
        var v = _voidest(on, energy)
        on[v] = True
        _splat(energy, kern, v, 1.0)
        if v == c:
            break
    var rank = List[Int]()
    for _ in range(M):
        rank.append(0)
    var proto_on = on.copy()
    var proto_e = energy.copy()
    for r in range(ones - 1, -1, -1):
        var c = _tightest(on, energy)
        on[c] = False
        _splat(energy, kern, c, -1.0)
        rank[c] = r
    on = proto_on^
    energy = proto_e^
    for r in range(ones, M):
        var v = _voidest(on, energy)
        on[v] = True
        _splat(energy, kern, v, 1.0)
        rank[v] = r
    var inv_m = 1.0 / Float32(M)
    var out = List[F4]()
    var i = 0
    while i < M:
        out.append(
            F4(
                (Float32(rank[i]) + 0.5) * inv_m,
                (Float32(rank[i + 1]) + 0.5) * inv_m,
                (Float32(rank[i + 2]) + 0.5) * inv_m,
                (Float32(rank[i + 3]) + 0.5) * inv_m,
            )
        )
        i += 4
    return out^
