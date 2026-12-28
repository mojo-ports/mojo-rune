# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/cpu/lightning.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Lightning tables for `Fx::Electric`: fractal bolts that strike, hold and re-strike down the same
# channel, their afterimages and forks, and the calm crawling border.
#
# Deviations (Mojo 1.3 has no closures, no slices borrowed from struct fields, no OnceLock):
# - `mpd`'s `amp(level)` closure is `amp_base * 2^(-0.62 * (level + amp_off))`: the arc uses
#   offset 0, the border offset 1 (the Rust closures compute the same product).
# - `blur3` returns a fresh list instead of a borrow of `blur.a`; `mpd` works on caller-owned lists
#   (`pts`, `nxt`) swapped in place, then `PingPong.peak` is updated by the caller.
# - `shrink_buf` and `finish_frame` release capacity in Rust. Lists here are rebuilt per use, so the
#   only observable part (buffers emptied) is kept and capacity is not managed.
# - `fork_slot` returns a tuple `(found, hk, age, life)` instead of `Option<ForkSlot>`.
# - Labelled `break 'strikes` is a `done` flag.

from std.math import atan, ceil, cos, exp, floor, isfinite, log2, pow, round, sin, sqrt, tanh
from rune_fx.lib import PI32, Shape, clampf, fin
from rune_fx.params import ElectricParams, ElectricStyle, ELECTRIC_ZAP_LIFE
from rune_fx.cpu.mod import gnoise, hu, push_samples, ss, u01
from rune_motion.value import Rect

comptime F4 = SIMD[DType.float32, 4]
comptime F32_MAX: Float32 = 3.4028234663852886e38
comptime MAX_STRANDS: Int = 3
comptime FORK_SAMPLES: Int = 16


def _u32(k: Int) -> UInt32:
    """Two's-complement low 32 bits of an integer (Rust `as u32`)."""
    return UInt32(k & 0xFFFFFFFF)


struct PingPong(Copyable, Movable):
    """Two scratch lists and the frame's high-water mark."""

    var a: List[Float32]
    var b: List[Float32]
    var peak: Int

    def __init__(out self):
        self.a = List[Float32]()
        self.b = List[Float32]()
        self.peak = 0

    def clear(mut self):
        self.a = List[Float32]()
        self.b = List[Float32]()
        self.peak = 0


struct LightningScratch(Copyable, Movable):
    """Reusable scratch buffers for `Fx::Electric` CPU table generation (`LightningScratch`).

    Call `begin_frame` before packing a frame's layers and `finish_frame` (or `clear` when no electric
    layer survived) afterward."""

    var paths: List[List[Float32]]
    var peak_paths: List[Int]
    var mpd: PingPong
    var blur: PingPong

    def __init__(out self):
        self.paths = List[List[Float32]]()
        self.peak_paths = List[Int]()
        for _ in range(MAX_STRANDS):
            self.paths.append(List[Float32]())
            self.peak_paths.append(0)
        self.mpd = PingPong()
        self.blur = PingPong()

    def begin_frame(mut self):
        """Resets per-frame high-water marks before preparing a frame's layers."""
        for j in range(MAX_STRANDS):
            self.peak_paths[j] = 0
        self.mpd.peak = 0
        self.blur.peak = 0

    def clear(mut self):
        """Drops all retained scratch buffers."""
        for j in range(MAX_STRANDS):
            self.paths[j] = List[Float32]()
        self.mpd.clear()
        self.blur.clear()
        self.begin_frame()

    def finish_frame(mut self):
        """End-of-frame hook (capacity shrink in Rust; a no-op here, see the file note)."""
        pass


def _disp(x0: Float32, t0: Float32, per0: Int, seed: UInt32, oct: Int) -> Float32:
    """Multi-octave lateral displacement for bolts, about [-1.6, 1.6]."""
    var x = x0
    var t = t0
    var a: Float32 = 1.0
    var s: Float32 = 0.0
    var n: Float32 = 0.0
    var per = per0
    for o in range(oct):
        s += a * gnoise(x, t, Int32(per), seed + UInt32(o) * 101)
        n += a
        if per > 0:
            x *= 2.0
            per *= 2
        else:
            x *= 2.07
        t *= 1.55
        a *= 0.5
    return s / n * 1.6


def _idx(i: Int, n: Int, wrap: Bool) -> Int:
    if wrap:
        return ((i % n) + n) % n
    return min(max(i, 0), n - 1)


def _blur3(v: List[Float32], radius: Float32, wrap: Bool, mut blur: PingPong) -> List[Float32]:
    """Approximate Gaussian blur (three box passes) of a sampled path, radius in samples.
    `wrap`: periodic (border loops) or clamped (arcs)."""
    if len(v) < 4 or not isfinite(radius) or radius <= 0.0:
        return v.copy()
    var n = len(v)
    var r = min(max(Int(floor(radius * 0.58 + 0.5)), 0), n // 2 - 1)
    if r == 0:
        return v.copy()
    blur.peak = max(blur.peak, n)
    var a = v.copy()
    var b = List[Float32](length=n, fill=0.0)
    var count = Float64(2 * r + 1)
    var last = n - 1
    for _ in range(3):
        var acc: Float64 = 0.0
        for k in range(-r, r + 1):
            acc += Float64(a[_idx(k, n, wrap)])
        var lo = _idx(-r, n, wrap)
        var hi = _idx(r + 1, n, wrap)
        var logical_lo = -r
        for out_i in range(n):
            var mean = acc / count
            if isfinite(mean):
                b[out_i] = Float32(min(max(mean, -Float64(F32_MAX)), Float64(F32_MAX)))
            else:
                b[out_i] = 0.0
            acc += Float64(a[hi]) - Float64(a[lo])
            if wrap:
                hi = 0 if hi == last else hi + 1
                lo = 0 if lo == last else lo + 1
            else:
                hi = min(hi + 1, last)
                logical_lo += 1
                lo = max(logical_lo, 0)
        swap(a, b)
    return a^


def _rrect_total(rect: Rect, r: Float32) -> Float32:
    """Perimeter of a rounded rect (`rrect_total`)."""
    var w: Float32 = max(rect.w, 0.0) if isfinite(rect.w) else 0.0
    var h: Float32 = max(rect.h, 0.0) if isfinite(rect.h) else 0.0
    var max_r = min(w, h) * 0.5
    var rr: Float32 = clampf(r, 0.0, max_r) if isfinite(r) else 0.0
    var b0 = w * 0.5 - rr
    var b1 = h * 0.5 - rr
    var total = 4.0 * (b1 + rr * PI32 * 0.5 + b0)
    return total if isfinite(total) else F32_MAX


def _gauss3(h: UInt32) -> Float32:
    """Roughly unit-variance gaussian from three uniforms."""
    return (u01(h) + u01(h + 1) + u01(h + 2) - 1.5) * 2.0


struct Strikes(Copyable, Movable):
    """Strike timing. Strike `k` starts at `(k + jitter) * period`, so strikes hold for 0.65 to 1.35
    periods. `period` = infinity (speed 0) is a single strike that never re-strikes."""

    var period: Float32
    var still: Bool
    var seed: UInt32

    def __init__(out self, speed: Float32, seed: UInt32):
        # Rust `period = inf` (speed 0) is `still`; `period` is unused then.
        self.still = not (isfinite(speed) and speed > 0.0)
        self.period = 0.0 if self.still else clampf(0.55 / speed, 0.05, 4.0)
        self.seed = hu(seed, 0x5157)

    def is_still(self) -> Bool:
        return self.still

    def start(self, k: Int) -> Float32:
        if self.is_still():
            return 0.0 if k <= 0 else F32_MAX * 10.0
        return (Float32(k) + 0.35 * u01(hu(self.seed, _u32(k)))) * self.period

    def at(self, t0: Float32) -> Tuple[Int, Float32, Float32]:
        """(current strike, its age, its duration)."""
        var t = fin(t0, 0.0)
        if self.is_still():
            return (0, max(t, 0.0), F32_MAX * 10.0)
        var kf = clampf(floor(t / self.period), -1.0e9, 1.0e9)
        var k = Int(kf)
        if t < self.start(k):
            k -= 1
        var s = self.start(k)
        var nxt = self.start(k + 1)
        return (k, max(fin(t - s, 0.0), 0.0), max(fin(nxt - s, self.period), 0.0))

    def channel(self, k: Int) -> UInt32:
        """Re-strikes reuse the channel's coarse shape for a few strikes, then it wanders off."""
        var c = Int(floor(Float32(k) / 3.0 + 0.5 * u01(hu(self.seed, 77))))
        return hu(self.seed ^ 0xC4A2, _u32(c))

    def strike_seed(self, k: Int) -> UInt32:
        return hu(self.seed ^ 0x3D1F, _u32(k))


def _strike_env(age: Float32, dur: Float32, flicker: Float32, h: UInt32) -> Float32:
    """Brightness of the live strike: a flash as the channel ionises, sometimes a return stroke down
    the same channel, then a settle while it holds."""
    var flash = 1.0 + 0.65 * exp(-age / 0.022)
    var a1 = dur * (0.3 + 0.4 * u01(h)) if isfinite(dur) else F32_MAX * 10.0
    var ret: Float32 = 0.0
    if u01(h + 1) < 0.6 and age > a1:
        ret = 0.7 * flicker * exp(-(age - a1) / 0.03)
    var settle = 0.72 + 0.28 * exp(-age / 0.12)
    return flash * settle + ret


def _zap_env(age: Float32, flicker: Float32, reduced: Bool, h: UInt32) -> Float32:
    """A single zap: the strike's flash, usually one re-strike down the same channel a few frames
    later, then the afterimage fades out by `ELECTRIC_ZAP_LIFE`."""
    var out = 1.0 - ss(0.6, 1.0, age / ELECTRIC_ZAP_LIFE)
    if reduced:
        return exp(-age / 0.15) * out
    var a1 = 0.07 + 0.06 * u01(h)
    var ret: Float32 = 0.0
    if age > a1:
        ret = (0.5 + 0.5 * flicker) * exp(-(age - a1) / 0.035)
    return ((1.0 + 0.65 * exp(-age / 0.022)) * exp(-age / 0.11) + ret) * out


def _ghost_env(g: Float32) -> Float32:
    """Afterimage of a strike `g` seconds after it was replaced."""
    return 0.9 * exp(-g / 0.07)


def _mpd(
    mut pts: List[Float32],
    periodic: Bool,
    levels: Int,
    amp_base: Float32,
    amp_off: Int,
    channel: UInt32,
    strike: UInt32,
    memory: Int,
) -> Int:
    """Midpoint displacement in place of `pts` (the coarse points: pinned arc ends, or a loop). Every
    level halves each segment and pushes the new midpoint sideways by `amp(level)` x gaussian. Levels
    below `memory` follow the channel seed (shared by re-strikes), finer ones the strike's own.
    Returns the final point count (the Rust `final_cap`)."""
    var final_cap: Int
    if periodic:
        final_cap = len(pts) << levels
    else:
        final_cap = ((len(pts) - 1) << levels) + 1
    for lv in range(levels):
        var m = len(pts)
        var seg = m if periodic else m - 1
        var sd = hu(channel if lv < memory else strike, UInt32(lv) * 7919 + 1)
        var a = amp_base * pow(Float32(2.0), Float32(-0.62) * Float32(lv + amp_off))
        var nxt = List[Float32]()
        for i in range(seg):
            var p0 = pts[i]
            var p1 = pts[(i + 1) % m]
            nxt.append(p0)
            nxt.append((p0 + p1) * 0.5 + a * _gauss3(hu(sd, UInt32(i) * 3)))
        if not periodic:
            nxt.append(pts[m - 1])
        swap(pts, nxt)
    return final_cap


def _resample(ctrl: List[Float32], mut out: List[Float32], periodic: Bool, limit: Float32):
    """Linear resample of control points: keeps the kinks sharp. `limit` soft-clamps the offset
    (0 flattens it)."""
    if len(ctrl) == 0 or len(out) == 0 or not isfinite(limit) or limit <= 0.0:
        for i in range(len(out)):
            out[i] = 0.0
        return
    var m = len(ctrl)
    var n = len(out)
    for i in range(n):
        var x: Float32
        if periodic:
            x = Float32(i) / Float32(n) * Float32(m)
        elif n > 1:
            x = Float32(i) / Float32(n - 1) * Float32(m - 1)
        else:
            x = 0.0
        var i0 = min(Int(floor(x)), m - 1)
        var f = x - Float32(i0)
        var i1 = (i0 + 1) % m if periodic else min(i0 + 1, m - 1)
        var d = ctrl[i0] + (ctrl[i1] - ctrl[i0]) * f
        out[i] = 0.0 if d != d else limit * tanh(d / limit)


def _fork_walk(hk: UInt32, length: Float32) -> List[Float32]:
    """A fork's sideways wander: a clamped random walk, so it kinks like the main bolt."""
    var s = List[Float32](length=FORK_SAMPLES, fill=0.0)
    if not isfinite(length) or length <= 0.0:
        return s^
    var acc: Float32 = 0.0
    var bound = length * 0.3
    for i in range(1, FORK_SAMPLES):
        acc = fin(acc + _gauss3(hu(hk, UInt32(100 + i))) * length * 0.07, acc)
        acc = clampf(acc, -bound, bound)
        s[i] = acc
    return s^


def _fork_env(age: Float32, life: Float32) -> Tuple[Float32, Float32, Float32]:
    """Fork envelope: (grow 0..1 as the branch shoots out, brightness, heat 1 -> 0 as it cools)."""
    var inv = 1.0 - min(age / 0.035, 1.0)
    var grow = 1.0 - inv * inv * inv
    var lifee = ss(0.0, 0.01, age) * exp(-age / (life * 0.4)) * (1.0 - ss(0.75 * life, life, age))
    return (grow, lifee, 1.0 - age / life)


def _arc_amp(p: ElectricParams, l: Float32) -> Float32:
    """Sideways scale of an arc's main bolt (pt)."""
    return fin(max(fin(p.amplitude, 0.0), 0.0) * sqrt(max(fin(l, 0.0), 0.0) / 100.0), 0.0)


def _arc_fork_len(l: Float32) -> Float32:
    if isfinite(l):
        return clampf(l * 0.16, 12.0, 80.0)
    return 12.0


def arc_reach(p: ElectricParams, l: Float32) -> Float32:
    """How far an arc's bolt and forks can reach off the A-B line, so bounds never clip them."""
    var forks: Float32 = 0.0
    if isfinite(p.forks) and p.forks > 0.0:
        forks = _arc_fork_len(l) * 1.1
    return fin(2.0 * _arc_amp(p, l) + forks, forks)


def _push_blurred(
    mut data: List[F4], v: List[Float32], glow: Float32, step: Float32, wrap: Bool, mut blur: PingPong
):
    if isfinite(step) and step > 0.0:
        var blurred = _blur3(v, fin(glow * 1.2 / step, 0.0), wrap, blur)
        push_samples(data, blurred)
    else:
        push_samples(data, v)


def _crawl(mut buf: List[Float32], cells: Int, speed: Float32, t: Float32, seed: UInt32, k: Float32, calm: Bool):
    """Brightness travelling around a border loop, so the current visibly flows."""
    var n = len(buf)
    var cc = max(cells // 3, 2)
    var sp = speed * 0.35 if calm else speed
    for i in range(n):
        var cx = Float32(i) / Float32(n) * Float32(cc)
        var c = 0.5 + 0.5 * gnoise(cx - t * sp * 0.08 * Float32(cc), t * 0.35 + k * 5.0, Int32(cc), seed + 3)
        if calm:
            buf[i] = 0.45 + 0.55 * ss(0.2, 0.8, c)
        else:
            buf[i] = 0.3 + 0.7 * ss(0.25, 0.75, c)


def _fork_slot(seed: UInt32, j: UInt32, t: Float32, rate: Float32, base_p: Float32, var_p: Float32) -> Tuple[Bool, UInt32, Float32, Float32]:
    """(found, hk, age, life) of the fork this slot shoots at time `t`, if any."""
    if not isfinite(t) or not isfinite(rate) or rate <= 0.0 or not isfinite(base_p) or not isfinite(var_p):
        return (False, UInt32(0), 0.0, 0.0)
    var hj = hu(seed, j * 977 + 13)
    var p = base_p + var_p * u01(hj)
    if not isfinite(p) or p <= 0.0:
        return (False, UInt32(0), 0.0, 0.0)
    var tau = t / p + u01(hj + 1)
    if not isfinite(tau):
        return (False, UInt32(0), 0.0, 0.0)
    var kk = floor(tau)
    var age = (tau - kk) * p
    var hk = hu(hj, _u32(Int(kk)))
    if u01(hk) > rate:
        return (False, UInt32(0), 0.0, 0.0)
    var life = 0.15 + 0.1 * u01(hk + 2)
    if not isfinite(age) or age < 0.0 or age > life:
        return (False, UInt32(0), 0.0, 0.0)
    return (True, hk, age, life)


def _start_of(zap: Optional[Float32], st: Strikes, ks: Int) -> Float32:
    """When strike `ks` began, on the layer clock (a zap is strike 0 only)."""
    if zap.__bool__():
        if ks == 0:
            return zap.value()
        return F32_MAX * 10.0
    return st.start(ks)


def _noise(reduced: Bool, flicker: Float32, t: Float32, j: Int, seed: UInt32) -> Float32:
    if reduced:
        return 1.0
    return 1.0 - flicker * 0.25 * (0.5 + 0.5 * gnoise(t * 14.0, Float32(j) * 3.7, 0, seed + 17))


def electric_with_scratch(
    p: ElectricParams,
    shape: Shape,
    t: Float32,
    seed: UInt32,
    reduced: Bool,
    mut data: List[F4],
    mut scratch: LightningScratch,
) -> F4:
    """Electric tables. Layout at `first`: [N, strands, forks, 0], [strand brightness k0..k2, 0],
    strands x N/4 displacement vec4s, strands x N/4 blurred displacement (halo path),
    (border: strands x N/4 crawl vec4s), forks x 6 vec4s.

    Arc and Border are lightning: a fractal (midpoint-displacement) bolt that strikes, holds, and
    re-strikes, mostly down the same channel. Strand 0 is the live strike; strands 1 and 2 are the
    previous strikes' afterimages. Forks branch off at the strike and die away."""
    var first = Float32(len(data))
    var amplitude = max(fin(p.amplitude, 0.0), 0.0)
    var freq = max(fin(p.frequency, 0.0), 0.0) / 100.0
    var speed = max(fin(p.speed, 0.0), 0.0)
    var glow = max(fin(p.glow, 0.0), 0.0)
    var flicker = clampf(fin(p.flicker, 0.0), 0.0, 1.0)
    var fork_len = max(fin(p.fork_len, 0.0), 0.0)
    var has_zap = p.zap.__bool__()
    var zap_t0: Float32 = p.zap.value() if has_zap else 0.0
    var strands = 1 if has_zap else min(max(Int(p.strands), 1), MAX_STRANDS)
    var rate: Float32 = 0.0 if reduced else max(fin(p.forks, 0.0), 0.0)
    var st = Strikes(0.0 if (reduced or has_zap) else speed, seed)
    var k: Int = 0
    var age: Float32 = 1.0
    var dur: Float32 = F32_MAX * 10.0
    if not (reduced and not has_zap):
        var sta = st.at(t - zap_t0)
        k = sta[0]
        age = sta[1]
        dur = sta[2]
    var still = reduced or st.is_still()
    var prev_gap: Float32 = 0.0
    if not still:
        prev_gap = max(fin(st.start(k) - st.start(k - 1), 0.0), 0.0)
    var bright = SIMD[DType.float32, 4](0.0)
    if has_zap:
        bright[0] = _zap_env(age, flicker, reduced, st.strike_seed(0)) * _noise(reduced, flicker, t, 0, seed)
    else:
        bright[0] = (1.0 if reduced else _strike_env(age, dur, flicker, st.strike_seed(k)) * _noise(reduced, flicker, t, 0, seed))
        bright[1] = 0.0 if still else _ghost_env(age) * _noise(reduced, flicker, t, 1, seed)
        bright[2] = 0.0 if still else _ghost_env(age + prev_gap) * _noise(reduced, flicker, t, 2, seed)
    var hdr = len(data)
    data.append(F4(0.0))
    data.append(F4(bright[0], bright[1], bright[2], 0.0))

    # Which union case: Arc, Border, or (neither) Charged.
    var arc_case = False
    var border_case = False
    var a = SIMD[DType.float32, 2](0.0)
    var b = SIMD[DType.float32, 2](0.0)
    match p.style:
        case ElectricStyle.Arc(a0, b0):
            arc_case = True
            a = a0
            b = b0
        case ElectricStyle.Border():
            border_case = True
        case _:
            pass
    if arc_case:
        a = SIMD[DType.float32, 2](fin(a[0], 0.0), fin(a[1], 0.0))
        b = SIMD[DType.float32, 2](fin(b[0], 0.0), fin(b[1], 0.0))
        var dx = Float64(b[0]) - Float64(a[0])
        var dy = Float64(b[1]) - Float64(a[1])
        var l64 = max(sqrt(dx * dx + dy * dy), 1.0)
        var l = fin(Float32(l64), F32_MAX)
        var nf = min(max(ceil(l), 32.0), 1024.0)
        var n = Int(nf)
        n = ((n + 3) // 4) * 4
        var step = l / Float32(n - 1)
        var amp = _arc_amp(p, l)
        var lv_f = log2(max(fin(l * freq * 6.0, 8.0), 8.0))
        var levels = min(max(Int(ceil(lv_f)), 3), 8)
        # Self-similar roughness: each halving keeps 2^-0.62 of the offset.
        var count = max(strands, 2)
        for j in range(count):
            var ks = k - j
            var pts = List[Float32](length=2, fill=0.0)
            _ = _mpd(pts, False, levels, amp * 0.65, 0, st.channel(ks), st.strike_seed(ks), 2)
            scratch.mpd.peak = max(scratch.mpd.peak, (((2 - 1) << levels) + 1))
            scratch.peak_paths[j] = max(scratch.peak_paths[j], n)
            var v = List[Float32](length=n, fill=0.0)
            _resample(pts, v, False, amp * 2.0)
            scratch.paths[j] = v^
        for j in range(strands):
            push_samples(data, scratch.paths[j])
        # The halo follows the blurred path (a real bloom of the line), so it never striates.
        for j in range(strands):
            _push_blurred(data, scratch.paths[j], glow, step, False, scratch.blur)
        var dir = SIMD[DType.float32, 2](Float32(dx / l64), Float32(dy / l64))
        var nrm = SIMD[DType.float32, 2](-dir[1], dir[0])
        var forks = 0
        var done = False
        for j in range(2):
            if done:
                break
            var ks = k - j
            var fage = t - _start_of(p.zap, st, ks)
            if not isfinite(fage):
                continue
            for c in range(3):
                if forks == 4:
                    done = True
                    break
                var hk = hu(st.strike_seed(ks) ^ 0xF04C, UInt32(c))
                var life = 0.07 + 0.13 * u01(hk + 2)
                if u01(hk) > rate or fage > life or fage < 0.0:
                    continue
                var u0 = 0.12 + 0.73 * u01(hk + 3)
                var i0 = min(max(Int(u0 * Float32(n - 1)), 2), n - 3)
                var path = scratch.paths[j].copy()
                var slope: Float32 = 0.0
                if step > 0.0:
                    slope = fin((path[i0 + 2] - path[i0 - 2]) / (4.0 * step), 0.0)
                var side: Float32 = 1.0 if u01(hk + 4) > 0.5 else -1.0
                # Branches lean on toward the far electrode, off the local direction of the bolt.
                var ang = atan(slope) + (0.35 + 0.5 * u01(hk + 5)) * side
                var length = _arc_fork_len(l) * (0.45 + 0.55 * u01(hk + 6))
                var o0 = fin(a[0] + dir[0] * u0 * l + nrm[0] * path[i0], 0.0)
                var o1 = fin(a[1] + dir[1] * u0 * l + nrm[1] * path[i0], 0.0)
                var sa = sin(ang)
                var ca = cos(ang)
                var fd0 = dir[0] * ca - dir[1] * sa
                var fd1 = dir[0] * sa + dir[1] * ca
                var env = _fork_env(fage, life)
                data.append(F4(o0, o1, fd0, fd1))
                data.append(F4(length, env[0], env[1] * max(bright[0], 0.6), env[2]))
                push_samples(data, _fork_walk(hk, length))
                forks += 1
        data[hdr] = F4(Float32(n), Float32(strands), Float32(forks), 0.0)
        return F4(first, Float32(n), Float32(forks), Float32(strands))

    if border_case:
        var total = _rrect_total(shape.rect, shape.radius)
        var nf = min(max(ceil(total), 64.0), 2048.0)
        var n = ((Int(nf) + 3) // 4) * 4
        var step = total / Float32(n)
        var cells = Int(min(max(round(fin(total * freq, 0.0)), 3.0), 4096.0))
        var count = max(strands, 2)
        for j in range(count):
            var ks = k - j
            var ch = st.channel(ks)
            var pts = List[Float32]()
            for i in range(cells):
                pts.append(fin(amplitude * 0.7 * _gauss3(hu(ch, UInt32(i) * 3 + 5)), 0.0))
            _ = _mpd(pts, True, 3, amplitude * 0.7, 1, ch, st.strike_seed(ks), 1)
            scratch.mpd.peak = max(scratch.mpd.peak, len(pts) << 3)
            scratch.peak_paths[j] = max(scratch.peak_paths[j], n)
            var v = List[Float32](length=n, fill=0.0)
            _resample(pts, v, True, amplitude * 1.7)
            scratch.paths[j] = v^
        for j in range(strands):
            push_samples(data, scratch.paths[j])
        for j in range(strands):
            _push_blurred(data, scratch.paths[j], glow, step, True, scratch.blur)
        scratch.blur.peak = max(scratch.blur.peak, n)
        var buf = List[Float32](length=n, fill=0.0)
        for j in range(strands):
            _crawl(buf, cells, speed, t, seed + UInt32(j) * 7919, Float32(j), False)
            push_samples(data, buf)
        var forks = 0
        var done = False
        for j in range(2):
            if done:
                break
            var ks = k - j
            var fage = t - _start_of(p.zap, st, ks)
            if not isfinite(fage):
                continue
            for c in range(3):
                if forks == 5:
                    done = True
                    break
                var hk = hu(st.strike_seed(ks) ^ 0xF04C, UInt32(c))
                var life = 0.07 + 0.13 * u01(hk + 2)
                if u01(hk) > rate or fage > life or fage < 0.0:
                    continue
                var i0 = min(Int(u01(hk + 3) * Float32(n)), n - 1)
                var length = fin(fork_len * (0.6 + 0.6 * u01(hk + 4)), 0.0)
                var env = _fork_env(fage, life)
                data.append(F4(Float32(i0) * step, total, scratch.paths[j][i0], 0.0))
                data.append(F4(length, env[0], env[1] * max(bright[0], 0.6), env[2]))
                push_samples(data, _fork_walk(hk, length))
                forks += 1
        data[hdr] = F4(Float32(n), Float32(strands), Float32(forks), 0.0)
        return F4(first, Float32(n), Float32(forks), Float32(strands))

    # Charged: the calm UI border keeps a continuously crawling hairline (no strikes).
    data[hdr + 1] = F4(1.0, 0.0, 0.0, 0.0)
    var total = _rrect_total(shape.rect, shape.radius)
    var nf = min(max(ceil(total), 64.0), 2048.0)
    var n = ((Int(nf) + 3) // 4) * 4
    var step = total / Float32(n)
    var cells = Int(min(max(round(fin(total * freq, 0.0)), 3.0), 4096.0))
    var sp = speed * 0.35
    var tm: Float32 = 0.0 if reduced else t
    scratch.peak_paths[0] = max(scratch.peak_paths[0], n)
    var buf = List[Float32](length=n, fill=0.0)
    for i in range(n):
        var x = Float32(i) / Float32(n) * Float32(cells)
        buf[i] = fin(_disp(x, tm * sp, cells, seed, 3) * amplitude, 0.0)
    push_samples(data, buf)
    _push_blurred(data, buf, glow, step, True, scratch.blur)
    _crawl(buf, cells, speed, tm, seed, 0.0, True)
    push_samples(data, buf)
    var forks = 0
    for j in range(5):
        var f = _fork_slot(seed, UInt32(j), t, rate * 0.5, 0.3, 0.25)
        if not f[0]:
            continue
        var hk = f[1]
        var length = fin(fork_len * 0.4 * (0.6 + 0.6 * u01(hk + 4)), 0.0)
        var env = _fork_env(f[2], f[3])
        data.append(F4(u01(hk + 3) * total, total, 0.0, 0.0))
        data.append(F4(length, env[0], env[1], env[2]))
        push_samples(data, _fork_walk(hk, length))
        forks += 1
    data[hdr] = F4(Float32(n), 1.0, Float32(forks), 0.0)
    return F4(first, Float32(n), Float32(forks), 1.0)
