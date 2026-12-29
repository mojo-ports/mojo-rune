# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/morph_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream morph_fast_tests.rs: 6 tests.

Ported and passing: best_cyclic_shift_bit_exact_ties_range_and_non_finite,
morph_and_trim_bit_exact_across_compound_edges.

Deferred (need the thread-local scratch pool, which this port does not keep; see morph/scratch.mojo):
- morph_scratch_lifecycle_reuse_trim_rest_and_epochs: pool pointer identity, trim and rest hooks, epochs.
- morph_scratch_reentrancy_and_borrow_contention: TLS RefCell borrow contention.
- morph_scratch_discards_on_unwind: needs catch_unwind (Mojo 1.3 has no unwinding).
- morph_scratch_isolated_across_threads: needs threads (none in Mojo 1.3).
"""

from std.math import cos, inf, isfinite, nan, sin
from std.testing import assert_true, assert_equal, TestSuite
from rune_shape.path import Path, Subpath, V2, dist
from rune_shape.shape import slice_polyline
from rune_vector.morph.mod import (
    MAX_MORPH_SAMPLES,
    EXACT_SHIFT_LIMIT,
    best_cyclic_shift,
    centroid,
    lerp,
    morph_paths,
    subpath_length,
    trim_path,
)

comptime TAU: Float32 = 6.28318548202514648
comptime F32_MAX: Float32 = 3.4028234663852886e38
comptime F32_MIN: Float32 = -3.4028234663852886e38


struct Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        var x = self.state
        x = x ^ (x << 13)
        x = x ^ (x >> 7)
        x = x ^ (x << 17)
        self.state = x
        return x

    def f32(mut self, s: Float32) -> Float32:
        var u = Float32(Int(self.next() >> 40)) / Float32(1 << 24)
        return (u * 2.0 - 1.0) * s

    def idx(mut self, hi: Int) -> Int:
        return Int(self.next() % UInt64(hi))


def bits(x: Float32) -> UInt32:
    return UInt32(x.to_bits())


def pt_bits_eq(a: V2, b: V2) -> Bool:
    return bits(a[0]) == bits(b[0]) and bits(a[1]) == bits(b[1])


def assert_bit_exact(got: Path, want: Path, ctx: String) raises:
    assert_equal(len(got.subpaths), len(want.subpaths), ctx + ": subpaths")
    for i in range(len(got.subpaths)):
        var g = got.subpaths[i].copy()
        var w = want.subpaths[i].copy()
        assert_equal(g.closed, w.closed, ctx + ": closed")
        assert_equal(len(g.points), len(w.points), ctx + ": len")
        for j in range(len(g.points)):
            assert_true(pt_bits_eq(g.points[j], w.points[j]), ctx + ": point")


def mksub(var pts: List[V2], closed: Bool) -> Subpath:
    var s = Subpath()
    s.points = pts^
    s.closed = closed
    return s^


def mkpath(var subs: List[Subpath]) -> Path:
    var p = Path()
    p.subpaths = subs^
    return p^


def poly(n: Int, r: Float32, phase: Float32) -> List[V2]:
    var out = List[V2]()
    for i in range(n):
        var ang = phase + TAU * (Float32(i) / Float32(n))
        out.append(V2(r * cos(ang), r * sin(ang)))
    return out^


def warped(n: Int, r: Float32, ph: Float32, mut rng: Rng) -> List[V2]:
    var out = List[V2]()
    for i in range(n):
        var ang = ph + TAU * (Float32(i) / Float32(n))
        var rr = r * (0.8 + 0.4 * (Float32(i % 7) / 6.0))
        out.append(V2(rr * cos(ang) + rng.f32(0.25), rr * sin(ang) + rng.f32(0.25)))
    return out^


def ref_cost(a: List[V2], b: List[V2], sh: Int) -> Float64:
    var total: Float64 = 0.0
    var n = len(a)
    for i in range(n):
        var bj = b[(i + sh) % n]
        var dx = Float64(a[i][0] - bj[0])
        var dy = Float64(a[i][1] - bj[1])
        total += dx * dx + dy * dy
    return total


def ref_best_shift(a: List[V2], b: List[V2]) -> Int:
    var n = len(a)
    if n <= 1 or len(b) != n:
        return 0
    var best_s = 0
    var best_c = ref_cost(a, b, 0)
    var cands = List[Int]()
    if n <= EXACT_SHIFT_LIMIT:
        for s in range(1, n):
            cands.append(s)
    else:
        var st = n // 64
        if st < 2:
            st = 2
        var s = st
        while s < n:
            cands.append(s)
            s += st
        var coarse_s = best_s
        for c in cands:
            var cc = ref_cost(a, b, c)
            if cc < best_c:
                best_c = cc
                coarse_s = c
        best_s = coarse_s
        cands = List[Int]()
        for d in range(1, st + 1):
            cands.append((best_s + d) % n)
            cands.append((best_s + n - (d % n)) % n)
    for c in cands:
        var cc = ref_cost(a, b, c)
        if cc < best_c:
            best_c = cc
            best_s = c
    return best_s


def ref_resample(pts: List[V2], closed: Bool, count: Int) -> List[V2]:
    var out = List[V2]()
    if count == 0 or len(pts) == 0:
        return out^
    var total = subpath_length(pts, closed)
    if len(pts) == 1 or count == 1 or not isfinite(total) or total <= 1e-6:
        for _ in range(count):
            out.append(pts[0])
        return out^
    var open = 0 if closed else 1
    var segs = len(pts) - open
    var denom = Float32(count - open)
    var idx = 0
    var acc: Float32 = 0.0
    var sa = pts[0]
    var sb = pts[1 % len(pts)]
    var slen = dist(sa, sb)
    for i in range(count):
        var target = total * (Float32(i) / denom)
        while idx + 1 < segs and acc + slen < target:
            acc += slen
            idx += 1
            sa = pts[idx]
            sb = pts[(idx + 1) % len(pts)]
            slen = dist(sa, sb)
        var f: Float32 = 0.0
        if slen > 1e-6:
            f = (target - acc) / slen
            if f < 0.0:
                f = 0.0
            if f > 1.0:
                f = 1.0
        out.append(lerp(sa, sb, f))
    return out^


def ref_morph(src: Path, dst: Path, t: Float32) -> Path:
    if not isfinite(t) or t == 0.0 or src == dst:
        return src.copy()
    if t == 1.0:
        return dst.copy()
    var tc = t
    if tc < -0.5:
        tc = -0.5
    if tc > 1.5:
        tc = 1.5
    var out = Path()
    var count = len(src.subpaths)
    if len(dst.subpaths) > count:
        count = len(dst.subpaths)
    for i in range(count):
        var has_a = i < len(src.subpaths)
        var has_b = i < len(dst.subpaths)
        if has_a and has_b and not (
            len(src.subpaths[i].points) == 0 and len(dst.subpaths[i].points) == 0
        ):
            var sa = src.subpaths[i].copy()
            var sb = dst.subpaths[i].copy()
            var closed = sa.closed or sb.closed
            var lo_n = 2
            if closed:
                lo_n = 3
            var n = len(sa.points)
            if len(sb.points) > n:
                n = len(sb.points)
            if n < lo_n:
                n = lo_n
            if n > MAX_MORPH_SAMPLES:
                n = MAX_MORPH_SAMPLES
            var ra: List[V2]
            if len(sa.points) == 0:
                ra = List[V2]()
                for _ in range(n):
                    ra.append(centroid(sb.points))
            else:
                ra = ref_resample(sa.points, sa.closed, n)
            var rb: List[V2]
            if len(sb.points) == 0:
                rb = List[V2]()
                for _ in range(n):
                    rb.append(centroid(sa.points))
            else:
                rb = ref_resample(sb.points, sb.closed, n)
            if closed:
                var shift = ref_best_shift(ra, rb)
                var rot = List[V2]()
                for k in range(len(rb)):
                    rot.append(rb[(k + shift) % len(rb)])
                rb = rot^
            var pts = List[V2]()
            for k in range(len(ra)):
                pts.append(lerp(ra[k], rb[k], tc))
            out.subpaths.append(mksub(pts^, closed))
        elif has_a and len(src.subpaths[i].points) > 0:
            var sa = src.subpaths[i].copy()
            var n = len(sa.points)
            if n > MAX_MORPH_SAMPLES:
                n = MAX_MORPH_SAMPLES
            var own = ref_resample(sa.points, sa.closed, n)
            var c = centroid(sa.points)
            var pts = List[V2]()
            for k in range(n):
                pts.append(lerp(own[k], c, tc))
            out.subpaths.append(mksub(pts^, sa.closed))
        elif has_b and len(dst.subpaths[i].points) > 0:
            var sb = dst.subpaths[i].copy()
            var n = len(sb.points)
            if n > MAX_MORPH_SAMPLES:
                n = MAX_MORPH_SAMPLES
            var own = ref_resample(sb.points, sb.closed, n)
            var c = centroid(sb.points)
            var pts = List[V2]()
            for k in range(n):
                pts.append(lerp(c, own[k], tc))
            out.subpaths.append(mksub(pts^, sb.closed))
    return out^


def ref_trim(path: Path, start: Float32, end: Float32, offset: Float32) -> Path:
    var s_in = start
    if isnan_f(s_in):
        s_in = 0.0
    else:
        s_in = clamp01(s_in)
    var e_in = end
    if isnan_f(e_in):
        e_in = 1.0
    else:
        e_in = clamp01(e_in)
    var span = e_in - s_in
    var out = Path()
    if span <= 1e-6 or len(path.subpaths) == 0:
        return out^
    if span >= 1.0 - 1e-6:
        return path.copy()
    var off = rem_euclid1(offset)
    if not isfinite(off):
        off = 0.0
    var total: Float32 = 0.0
    for sub in path.subpaths:
        total += subpath_length(sub.points, sub.closed)
    if not isfinite(total) or total <= 1e-6:
        return out^
    var s0 = rem_euclid1(s_in + off)
    var ranges = List[Tuple[Float32, Float32]]()
    if s0 + span <= 1.0:
        ranges.append((s0 * total, (s0 + span) * total))
    else:
        ranges.append((s0 * total, total))
        ranges.append((Float32(0.0), (s0 + span - 1.0) * total))
    for r in ranges:
        var a = r[0]
        var b = r[1]
        if b <= a + 1e-6:
            continue
        var done: Float32 = 0.0
        for sub in path.subpaths:
            var l = subpath_length(sub.points, sub.closed)
            if l <= 0.0:
                continue
            var lo = a if a > done else done
            var hi = b if b < done + l else done + l
            if lo <= done + 1e-6 and hi >= done + l - 1e-6:
                out.subpaths.append(sub.copy())
            elif hi > lo + 1e-6:
                var ring = sub.points.copy()
                if sub.closed and len(sub.points) > 0:
                    ring.append(sub.points[0])
                var cut = slice_polyline(ring, lo - done, hi - done)
                if len(cut) >= 2:
                    out.subpaths.append(mksub(cut^, False))
            done += l
    return out^


def isnan_f(x: Float32) -> Bool:
    return x != x


def clamp01(x: Float32) -> Float32:
    if x < 0.0:
        return 0.0
    if x > 1.0:
        return 1.0
    return x


def rem_euclid1(v: Float32) -> Float32:
    var r = v % 1.0
    if r < 0.0:
        r += 1.0
    return r


def test_best_cyclic_shift_bit_exact_ties_range_and_non_finite() raises:
    var rng = Rng(0x9E37_79B9_7F4A_7C15)
    for n in range(3, 513):
        var a = warped(n, 25.0, 0.17, rng)
        var b = warped(n, 24.5, 0.17 + Float32(n) * 0.11, rng)
        assert_equal(best_cyclic_shift(a, b), ref_best_shift(a, b), "warped")
        var rot = List[V2]()
        for k in range(n):
            rot.append(a[(k + n - n // 2) % n])
        assert_equal(best_cyclic_shift(a, rot), ref_best_shift(a, rot), "rot")
    var ns = List[Int]()
    for v in [3, 4, 5, 6, 8, 12, 16, 64, 128, 129, 200, 256, 512]:
        ns.append(v)
    for n in ns:
        var a = poly(n, 10.0, 0.0)
        var b = poly(n, 10.0, TAU / (2.0 * Float32(n)))
        assert_equal(best_cyclic_shift(a, a), 0, "id tie")
        assert_equal(best_cyclic_shift(a, b), ref_best_shift(a, b), "half tie")
    var a1 = List[V2]()
    a1.append(V2(Float32(nan[DType.float64]()), 0.0))
    a1.append(V2(1.0, 0.0))
    a1.append(V2(0.0, 1.0))
    var b1 = List[V2]()
    b1.append(V2(1.0, 0.0))
    b1.append(V2(0.0, 1.0))
    b1.append(V2(2.0, 0.0))
    assert_equal(best_cyclic_shift(a1, b1), ref_best_shift(a1, b1), "nan")
    var a16 = List[V2]()
    var b16 = List[V2]()
    for _ in range(16):
        a16.append(V2(F32_MAX, 0.0))
        b16.append(V2(F32_MIN, 0.0))
    a16[11] = V2(0.0, 0.0)
    b16[3] = V2(0.0, 0.0)
    assert_equal(best_cyclic_shift(a16, b16), ref_best_shift(a16, b16), "extremes")
    a16[15] = V2(0.0, Float32(nan[DType.float64]()))
    assert_equal(best_cyclic_shift(a16, b16), ref_best_shift(a16, b16), "nan tail")


def test_morph_and_trim_bit_exact_across_compound_edges() raises:
    var rng = Rng(0xD1B5_4A32_D192_ED03)
    var fixtures = List[Path]()
    fixtures.append(Path())
    var e0 = List[Subpath]()
    e0.append(mksub(List[V2](), False))
    var one = List[V2]()
    one.append(V2(3.0, -4.0))
    e0.append(mksub(one^, True))
    fixtures.append(mkpath(e0^))
    var two = List[V2]()
    two.append(V2(0.0, 0.0))
    two.append(V2(10.0, 5.0))
    var e2 = List[Subpath]()
    e2.append(mksub(two^, True))
    fixtures.append(mkpath(e2^))
    var five = List[V2]()
    for _ in range(5):
        five.append(V2(2.0, 2.0))
    var tiny = List[V2]()
    tiny.append(V2(0.0, 0.0))
    tiny.append(V2(1e-8, 0.0))
    var e3 = List[Subpath]()
    e3.append(mksub(five^, True))
    e3.append(mksub(tiny^, False))
    fixtures.append(mkpath(e3^))
    var e4 = List[Subpath]()
    e4.append(mksub(poly(6, 20.0, 0.0), False))
    e4.append(mksub(poly(8, 12.0, 0.2), True))
    fixtures.append(mkpath(e4^))
    var e5 = List[Subpath]()
    e5.append(mksub(poly(129, 15.0, 0.3), True))
    var tri = List[V2]()
    tri.append(V2(1.0, 2.0))
    tri.append(V2(9.0, 4.0))
    tri.append(V2(3.0, 11.0))
    e5.append(mksub(tri^, False))
    e5.append(mksub(poly(4, 5.0, 0.0), True))
    fixtures.append(mkpath(e5^))
    var nanpts = List[V2]()
    nanpts.append(V2(Float32(nan[DType.float64]()), 0.0))
    nanpts.append(V2(10.0, 0.0))
    nanpts.append(V2(0.0, 10.0))
    var infpts = List[V2]()
    infpts.append(V2(Float32(inf[DType.float64]()), 1.0))
    infpts.append(V2(2.0, 3.0))
    var e6 = List[Subpath]()
    e6.append(mksub(nanpts^, True))
    e6.append(mksub(infpts^, False))
    fixtures.append(mkpath(e6^))
    var e7 = List[Subpath]()
    e7.append(mksub(poly(600, 30.0, -0.4), True))
    fixtures.append(mkpath(e7^))

    var ts = List[Float32]()
    for v in [-0.8, -0.5, -0.0, 0.0, 0.37, 0.5, 1.0, 1.35, 1.5, 2.0]:
        ts.append(Float32(v))
    ts.append(Float32(nan[DType.float64]()))
    ts.append(Float32(inf[DType.float64]()))
    for i in range(len(fixtures)):
        for j in range(len(fixtures)):
            for t in ts:
                assert_bit_exact(
                    morph_paths(fixtures[i], fixtures[j], t),
                    ref_morph(fixtures[i], fixtures[j], t),
                    "m",
                )
        var cases = List[Tuple[Float32, Float32, Float32]]()
        cases.append((Float32(0.0), Float32(0.0), Float32(0.0)))
        cases.append((Float32(0.0), Float32(1.0), Float32(0.2)))
        cases.append((Float32(0.15), Float32(0.72), Float32(0.0)))
        cases.append((Float32(0.2), Float32(0.85), Float32(0.65)))
        cases.append((Float32(0.1), Float32(0.4), Float32(-1.3)))
        cases.append((Float32(nan[DType.float64]()), Float32(0.5), Float32(inf[DType.float64]())))
        for c in cases:
            assert_bit_exact(
                trim_path(fixtures[i], c[0], c[1], c[2]),
                ref_trim(fixtures[i], c[0], c[1], c[2]),
                "tr",
            )
    for k in range(80):
        var a = random_path(rng)
        var b = random_path(rng)
        var t = rng.f32(1.5)
        assert_bit_exact(morph_paths(a, b, t), ref_morph(a, b, t), "r " + String(k))


def random_path(mut rng: Rng) -> Path:
    var nsub = rng.idx(5)
    var subs = List[Subpath]()
    for _ in range(nsub):
        var npts = rng.idx(24)
        var pts = List[V2]()
        for _ in range(npts):
            pts.append(V2(rng.f32(50.0), rng.f32(50.0)))
        var closed = rng.next() & 1 == 0
        subs.append(mksub(pts^, closed))
    return mkpath(subs^)


# Markers for the 4 upstream pool tests (morph_fast_tests.rs). Not discovered by TestSuite (no
# `test_` prefix), so they never count as passing. Each reason is the concrete mechanism that the
# port cannot express; the recorded deviation is in morph/scratch.mojo (no thread-local pool).


def marker_morph_scratch_lifecycle_reuse_trim_rest_and_epochs() raises:
    """Upstream morph_scratch_lifecycle_reuse_trim_rest_and_epochs. Reason: asserts pointer identity
    of buffers parked in the thread-local morph pool (`parked()`, `ptr::eq`), the trim and rest hook
    epochs (`run_thread_trim_hooks`, `run_thread_rest_hooks`) and the RAII `MorphScratchGuard`
    checkout order. The port has no thread-local pool or hook registration (morph/scratch.mojo)."""
    pass


def marker_morph_scratch_reentrancy_and_borrow_contention() raises:
    """Upstream morph_scratch_reentrancy_and_borrow_contention. Reason: the test holds a `RefCell`
    borrow of the thread-local `MORPH_SCRATCH` cell and expects the morph inside it to succeed, and
    checks that a nested `with_morph_scratch` gets a distinct buffer. Both need the TLS cell, which
    the port does not have (morph/scratch.mojo). The nested-call output check is covered by the
    reentrant sink test in test_morph_scratch.mojo."""
    pass


def marker_morph_scratch_discards_on_unwind() raises:
    """Upstream morph_scratch_discards_on_unwind. Reason: `catch_unwind` around a `panic!` inside
    `with_morph_scratch`, expecting the scratch to be dropped. Mojo 1.3 has no unwinding and no
    `catch_unwind`, so a panic cannot be caught and the discard cannot be observed."""
    pass


def marker_morph_scratch_isolated_across_threads() raises:
    """Upstream morph_scratch_isolated_across_threads. Reason: spawns an OS thread that must see an
    empty thread-local pool while the main thread keeps its own. Mojo 1.3 has no threads and the port
    has no thread-local storage, so the isolation property has no referent."""
    pass


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
