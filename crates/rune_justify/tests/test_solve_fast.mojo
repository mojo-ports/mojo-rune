# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-justify/src/solve_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bit-exact parity, validation precedence, and scratch-reuse tests for `solve_with_scratch`."""
from std.math import isfinite
from std.testing import assert_true, assert_equal, TestSuite
from rune_justify.lib import Paragraph, Options, Mode, Ending, LineCount, Layout, Line, Invalid, SolveResult, line_count_eq
from rune_justify.solve import solve, solve_with_scratch, SolveScratch
from rune_justify.tests.test_common import *

comptime CUBE_ROOT_2 = 1.2599210498948732


struct Rng(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next_u32(mut self) -> UInt64:
        self.s = self.s * 6364136223846793005 + 1442695040888963407
        return self.s >> 32

    def f64(mut self) -> Float64:
        return Float64(self.next_u32()) / 4294967296.0

    def below(mut self, n: Int) -> Int:
        return Int(self.f64() * Float64(n))


def bits_eq(a: Float64, b: Float64) -> Bool:
    return a.to_bits() == b.to_bits()


def assert_layout_bits_eq(a: Layout, b: Layout, ctx: String) raises:
    assert_true(bits_eq(a.cost, b.cost), ctx + ": cost")
    assert_equal(a.candidates, b.candidates)
    assert_equal(len(a.lines), len(b.lines))
    for i in range(len(a.lines)):
        ref x = a.lines[i]
        ref y = b.lines[i]
        var same = (
            x.start == y.start
            and x.end == y.end
            and bits_eq(x.width, y.width)
            and bits_eq(x.natural, y.natural)
            and bits_eq(x.word_spacing, y.word_spacing)
            and bits_eq(x.tracking, y.tracking)
            and bits_eq(x.hanging, y.hanging)
            and bits_eq(x.opening, y.opening)
            and bits_eq(x.residual, y.residual)
            and bits_eq(x.cost, y.cost)
            and x.relaxed == y.relaxed
            and x.last == y.last
            and x.fitness == y.fitness
        )
        assert_true(same, ctx + ": line " + String(i))


def all_fin(s: List[Float64]) -> Bool:
    for i in range(len(s)):
        if not isfinite(s[i]):
            return False
    return True


def non_neg(s: List[Float64]) -> Bool:
    for i in range(len(s)):
        if not isfinite(s[i]) or s[i] < 0.0:
            return False
    return True


def non_dec(s: List[Float64]) -> Bool:
    for i in range(1, len(s)):
        if not (s[i] >= s[i - 1]):
            return False
    return True


def ref_bounds_lo(s: List[Float64]) -> Float64:
    if len(s) == 0:
        return 0.0
    var lo = s[0]
    for i in range(1, len(s)):
        lo = min(lo, s[i])
    return lo


def ref_bounds_hi(s: List[Float64]) -> Float64:
    if len(s) == 0:
        return 0.0
    var hi = s[0]
    for i in range(1, len(s)):
        hi = max(hi, s[i])
    return hi


def first_or0(s: List[Float64]) -> Float64:
    return s[0] if len(s) > 0 else 0.0


def last_or0(s: List[Float64]) -> Float64:
    return s[len(s) - 1] if len(s) > 0 else 0.0


def ref_validate(p: Paragraph, measure: List[Float64], o: Options) -> Optional[Invalid]:
    if len(measure) == 0:
        return Invalid.Measure
    for i in range(len(measure)):
        if not isfinite(measure[i]) or measure[i] <= 0.0:
            return Invalid.Measure
    var n = p.len()
    var gaps_ok: Bool
    if n == 0:
        gaps_ok = len(p.gaps) == 0 and len(p.opportunities) == 0
    else:
        gaps_ok = (len(p.gaps) == n or len(p.gaps) == n + 1) and len(p.opportunities) == len(p.gaps)
    var lengths_ok = (
        len(p.widths) == n + 1
        and len(p.characters) == n + 1
        and len(p.inner) == n + 1
        and len(p.end_hangs) == n
        and len(p.start_hangs) == n
        and gaps_ok
    )
    var pro_ok = True
    if p.has_protrusions:
        pro_ok = (
            len(p.start_protrusions) == n
            and non_neg(p.start_protrusions)
            and len(p.end_protrusions) == n
            and non_neg(p.end_protrusions)
        )
    if (
        not lengths_ok
        or not all_fin(p.widths)
        or not all_fin(p.characters)
        or not all_fin(p.inner)
        or not all_fin(p.gaps)
        or not all_fin(p.opportunities)
        or not non_dec(p.characters)
        or not non_dec(p.inner)
        or not non_dec(p.opportunities)
        or not non_neg(p.end_hangs)
        or not non_neg(p.start_hangs)
        or not pro_ok
    ):
        return Invalid.Measure
    var w_lo = ref_bounds_lo(p.widths)
    var w_hi = ref_bounds_hi(p.widths)
    var g_lo = ref_bounds_lo(p.gaps)
    var g_hi = ref_bounds_hi(p.gaps)
    var ws = w_hi - w_lo
    var gs = g_hi - g_lo
    var o_lo = first_or0(p.opportunities)
    var o_hi = last_or0(p.opportunities)
    var i_lo = first_or0(p.inner)
    var i_hi = last_or0(p.inner)
    var c_lo = first_or0(p.characters)
    var c_hi = last_or0(p.characters)
    var nf = Float64(n)
    if (
        not isfinite(ws)
        or not isfinite(gs)
        or not isfinite(ws + gs)
        or not isfinite(ws + g_hi - g_lo)
        or not isfinite(-ws + g_lo - g_hi)
        or not isfinite(o_hi - o_lo)
        or not isfinite(o_hi + i_hi)
        or not isfinite(o_hi - o_lo + i_hi - i_lo)
        or not isfinite(c_hi - c_lo + nf)
        or not isfinite(c_hi + nf)
    ):
        return Invalid.Measure
    if o.lines:
        match o.lines.value():
            case LineCount.Exactly(k):
                if k == 0:
                    return Invalid.LineCount
            case LineCount.Ragged():
                pass
    var numeric: List[Float64] = [
        o.stretch, o.shrink, o.tracking, o.compression_penalty, o.emergency_stretch,
        o.hanging, o.opening, o.protrusion, o.adjacent_penalty, o.last_line, o.widow_penalty,
    ]
    for i in range(len(numeric)):
        if not isfinite(numeric[i]) or numeric[i] < 0.0:
            return Invalid.Policy
    var fr: List[Float64] = [o.shrink, o.last_line, o.hanging, o.opening, o.protrusion]
    for i in range(len(fr)):
        if fr[i] > 1.0:
            return Invalid.Policy
    if not p.is_empty() and not (p.space > 0.0 and isfinite(p.space)):
        return Invalid.Space
    return None


def ref_cube(v: Float64) -> Float64:
    return v * v * v


def ref_sign(v: Float64) -> Float64:
    return 1.0 if v > 0.0 else (-1.0 if v < 0.0 else 0.0)


def ref_clamp(v: Float64) -> Float64:
    return max(min(v, fmax()), -fmax())


def ref_max_cost(words: Int) -> Float64:
    return fmax() / (Float64(words + 2) * 2.0)


def ref_overflow(r: Float64, mode: Mode) -> Float64:
    if mode == Mode.Balanced:
        return 1e6 + r * r * 1e4
    return 1e4 + r * r * 100.0


def ref_flex(gaps: Float64, space: Float64, flex: Float64) -> Float64:
    if gaps <= 0.0 or space <= 0.0 or flex <= 0.0:
        return 0.0
    var t = gaps * (space * flex)
    return gaps * space * flex if t == 0.0 else t


def ref_fit_line(p: Paragraph, o: Options, start: Int, end: Int, width: Float64, emergency: Bool) raises -> Line:
    var gaps = p.get_opportunities(start, end)
    var chars = p.get_characters(start, end)
    var natural = p.natural(start, end)
    var last = end == p.len()
    var end_pro = p.end_protrusions[end - 1] if p.has_protrusions else 0.0
    var hanging = max(p.end_hangs[end - 1] * o.hanging, end_pro * o.protrusion)
    var opening = (p.start_protrusions[start] * o.protrusion) if p.has_protrusions else (p.start_hangs[start] * o.opening)
    var tgt = ref_clamp(width + hanging + opening)
    var delta = Float64(0.0) if (last and natural <= tgt) else ref_clamp(tgt - natural)
    var flex = o.stretch if delta >= 0.0 else o.shrink
    var sp_b = ref_flex(gaps, p.space, flex)
    var tr_b = chars * o.tracking
    var cap = sp_b + tr_b
    assert_true(isfinite(cap), "ref_solve_finite requires finite capacity")
    var sgn = ref_sign(delta)
    var ratio = Float64(0.0)
    var ws = Float64(0.0)
    var tr = Float64(0.0)
    var res = Float64(0.0)
    var unb = Float64(0.0)
    if delta == 0.0:
        pass
    elif cap == 0.0:
        res = delta
        unb = sgn * pinf()
    else:
        ratio = min(abs(delta) / cap, 1.0)
        ws = ref_clamp(sgn * ratio * sp_b / gaps) if gaps > 0.0 else 0.0
        tr = sgn * ratio * o.tracking
        res = delta - sgn * ratio * cap
        unb = delta / cap
    var strain: Float64
    if emergency and delta > 0.0:
        strain = 100.0 * ref_cube(delta / max(p.space, cap + min(width * o.emergency_stretch, gaps * p.space)))
    elif o.mode == Mode.Balanced:
        var extra = Float64(0.0) if res == 0.0 else abs(res) / max(max(cap, gaps * p.space), p.space)
        strain = 100.0 * ref_cube(ratio + extra)
    else:
        strain = ref_cube(ratio) * 100.0
    var missing = max(ref_clamp(o.last_line * width - natural), 0.0)
    var ending = Float64(0.0)
    if last and start > 0 and o.widow_penalty > 0.0 and missing > 0.0:
        if o.ending == Ending.Fit:
            var sb = sp_b if delta >= 0.0 else ref_flex(gaps, p.space, o.stretch)
            ending = o.widow_penalty / 300.0 * min(100.0 * ref_cube(missing / max(p.space, sb + tr_b)), 10000.0)
        elif width > 0.0:
            var r = missing / width
            ending = o.widow_penalty * (r * r)
    var relaxed = False
    if o.mode != Mode.Strict and gaps > 0.0 and res != 0.0:
        var lo = ref_clamp(-p.space * o.shrink)
        var sp = max(min(ws + res / gaps, fmax()), lo)
        var adj_sp = sp - ws
        relaxed = abs(adj_sp) > 1e-9
        res = ref_clamp(res - adj_sp * gaps)
        if abs(res) < 1e-9:
            res = 0.0
        ws = sp
    var failure = Float64(0.0)
    if abs(res) > 0.01:
        failure = ref_overflow(res, o.mode if res < 0.0 else Mode.Strict)
    var w_strain: Float64
    if delta < 0.0:
        w_strain = 0.0 if o.compression_penalty == 0.0 else strain * o.compression_penalty
    else:
        w_strain = strain
    var cost = min(1.0 + w_strain + failure + ending, ref_max_cost(p.len()))
    if o.mode == Mode.Balanced and o.emergency_stretch > 0.0 and not emergency and (
        delta > cap * CUBE_ROOT_2 + 0.01 or abs(res) > 0.01
    ):
        cost = pinf()
    var fitness = 0 if unb < -0.5 else (1 if unb <= 0.5 else (2 if unb <= 1.0 else 3))
    return Line(
        start=start, end=end, width=width, natural=natural, word_spacing=ws, tracking=tr,
        hanging=hanging, opening=opening, residual=res, relaxed=relaxed, cost=cost, last=last, fitness=fitness,
    )


def ref_compressed(p: Paragraph, o: Options, w: Float64, sp: Float64, ch: Float64) -> Bool:
    return w - ref_flex(sp, p.space, o.shrink) >= ch * o.tracking


def any_fin(c: List[Float64], a: Int, b: Int) -> Bool:
    for i in range(a, b):
        if c[i] != pinf():
            return True
    return False


def ref_solve_finite(p: Paragraph, measure: List[Float64], o: Options) raises -> Layout:
    assert_true(not ref_validate(p, measure, o))
    var n = p.len()
    var cap_lines = n
    if o.lines:
        match o.lines.value():
            case LineCount.Exactly(k):
                if k <= n:
                    cap_lines = k
            case LineCount.Ragged():
                pass
    var wc = min(len(measure), max(cap_lines, 1))
    var widths = List[Float64]()
    for i in range(wc):
        widths.append(measure[i])
    var raw_target = 0
    if o.lines:
        match o.lines.value():
            case LineCount.Exactly(k):
                raw_target = k
            case LineCount.Ragged():
                var lines = 0
                var start = 0
                while start < n:
                    var end = start + 1
                    while end < n and p.natural(start, end + 1) <= widths[min(lines, len(widths) - 1)]:
                        end += 1
                    lines += 1
                    start = end
                raw_target = lines
    var target = raw_target if raw_target <= n else 0
    var fitnesses = 4 if o.adjacent_penalty != 0.0 else 1
    var lines_dim = target + 1 if target > 0 else len(widths)
    var states = fitnesses * lines_dim
    var origin = 1 if fitnesses == 4 else 0
    var open = target if target > 0 else lines_dim
    var finals_from = target * fitnesses
    var finals = fitnesses if target > 0 else states
    var widest = Float64(0.0)
    for i in range(len(widths)):
        widest = max(widest, widths[i])
    var max_cost = ref_max_cost(n)
    var adj = min(o.adjacent_penalty, max_cost)
    var max_opening = Float64(0.0)
    for i in range(n):
        if p.has_protrusions:
            max_opening = max(max_opening, p.start_protrusions[i] * o.protrusion)
        else:
            max_opening = max(max_opening, p.start_hangs[i] * o.opening)
    var monotone = True
    for i in range(n):
        if not ref_compressed(p, o, p.widths[i + 1] - p.widths[i], p.inner[i + 1] - p.inner[i], p.characters[i + 1] - p.characters[i]):
            monotone = False
    for i in range(1, n):
        if not ref_compressed(p, o, p.gaps[i] - p.gaps[i - 1], p.opportunities[i] - p.opportunities[i - 1], 1.0):
            monotone = False
    var balanced_first = o.mode == Mode.Balanced and o.emergency_stretch > 0.0
    var cells = (n + 1) * states
    var costs = List[Float64]()
    costs.resize(cells, pinf())
    var previous = List[Int]()
    previous.resize(cells, 0)
    var reachable = List[Int]()
    reachable.resize(n + 1, 0)
    var candidates = 0
    var emergency = False
    for pass_ in range(2):
        emergency = pass_ == 1
        if pass_ > 0:
            for i in range(len(costs)):
                costs[i] = pinf()
        costs[origin] = 0.0
        var count = 1
        reachable[0] = 0
        for end in range(1, n + 1):
            for ri in range(count):
                var index = count - 1 - ri
                var start = reachable[index]
                var fitted = False
                var last_cand = Line()
                for l in range(open):
                    var base = start * states + l * fitnesses
                    if not any_fin(costs, base, base + fitnesses):
                        continue
                    last_cand = ref_fit_line(p, o, start, end, widths[min(l, len(widths) - 1)], emergency)
                    fitted = True
                    candidates += 1
                    var tgt = end * states + min(l + 1, lines_dim - 1) * fitnesses + (last_cand.fitness if fitnesses == 4 else 0)
                    for f in range(fitnesses):
                        var src = base + f
                        var jump = start > 0 and abs(f - last_cand.fitness) > 1
                        var c = costs[src] + last_cand.cost + (adj if jump else 0.0)
                        if c < costs[tgt]:
                            costs[tgt] = c
                            previous[tgt] = src
                if not fitted:
                    continue
                var bound = last_cand.residual + (widest - last_cand.width) + max_opening - last_cand.opening
                var tight = Float64(0.0)
                var l = min(1, lines_dim - 1)
                while l < lines_dim and l <= end:
                    tight = max(tight, costs[end * states + l * fitnesses])
                    l += 1
                if monotone and bound < -0.01 and (
                    (not emergency and balanced_first) or min(1.0 + ref_overflow(bound, o.mode), max_cost) >= tight
                ):
                    break
            if any_fin(costs, end * states, end * states + states):
                reachable[count] = end
                count += 1
        if any_fin(costs, n * states + finals_from, n * states + finals_from + finals):
            break
    var terminal = n * states + finals_from
    for i in range(terminal + 1, n * states + finals_from + finals):
        if costs[i] < costs[terminal]:
            terminal = i
    var lines = List[Line]()
    var slot = terminal
    while slot >= states:
        var src = previous[slot]
        var line = ref_fit_line(p, o, src // states, slot // states, widths[min(src % states // fitnesses, len(widths) - 1)], emergency)
        if src // states > 0 and abs((src % fitnesses) - line.fitness) > 1:
            line.cost += adj
        lines.append(line)
        slot = src
    lines.reverse()
    return Layout(lines^, costs[terminal], candidates)


def test_bit_exact_parity_across_modes_protrusions_and_scratch_reuse() raises:
    var rng = Rng(0x50A30001CAFEBABE)
    var scratch = SolveScratch()
    var para = Paragraph(4.0)
    for cs in range(240):
        var n: Int
        if cs == 0 or cs % 37 == 0:
            n = 0
        elif cs == 1:
            n = 1
        else:
            n = 1 + rng.below(18)
        var space = 0.0 if (n == 0 and cs % 2 == 0) else 0.5 + Float64(rng.below(120)) * 0.1
        para.clear(space)
        for i in range(n):
            var w: Float64
            if rng.below(15) == 0:
                w = -(Float64(rng.below(5)) * 0.5)
            else:
                w = 2.0 + Float64(rng.below(56)) * 0.75
            var chs = Float64(rng.below(10)) * 0.5
            var inn = rng.below(3)
            para.push_word(w, chs, inn)
            if rng.below(3) == 0:
                para.set_end_hang(i, Float64(rng.below(6)) * 0.5)
            if rng.below(3) == 0:
                para.set_start_hang(i, Float64(rng.below(6)) * 0.5)
            if i + 1 < n or rng.below(4) == 0:
                var gw: Float64
                if rng.below(16) == 0:
                    gw = -0.5
                else:
                    gw = space * (0.5 + rng.f64())
                para.push_gap(gw, rng.below(3))
        if rng.below(3) == 0:
            var a = List[Float64]()
            var b = List[Float64]()
            for _ in range(n):
                a.append(Float64(rng.below(8)) * 0.4)
            for _ in range(n):
                b.append(Float64(rng.below(8)) * 0.4)
            para.set_protrusions(a^, b^)
        var m_len = 1 if cs % 5 == 0 else 1 + rng.below(6)
        var widths = List[Float64]()
        for _ in range(m_len):
            widths.append(4.0 + Float64(rng.below(260)) * 0.5)
        var o = Options()
        o.stretch = 0.0 if rng.below(5) == 0 else Float64(rng.below(30)) * 0.1
        o.shrink = Float64(rng.below(11)) * 0.1
        o.mode = Mode.Balanced if rng.below(2) == 0 else Mode.Strict
        o.tracking = 25.0 if rng.below(8) == 0 else Float64(rng.below(10)) * 0.2
        o.compression_penalty = 0.0 if rng.below(6) == 0 else Float64(rng.below(40)) * 0.25
        o.emergency_stretch = 0.0 if rng.below(3) == 0 else Float64(rng.below(20)) * 0.05
        o.hanging = Float64(rng.below(11)) * 0.1
        o.opening = Float64(rng.below(11)) * 0.1
        o.protrusion = Float64(rng.below(11)) * 0.1
        o.adjacent_penalty = 0.0 if rng.below(4) == 0 else Float64(rng.below(20)) * 20.0
        o.last_line = Float64(rng.below(11)) * 0.1
        o.ending = Ending.Fit if rng.below(2) == 0 else Ending.Soft
        o.widow_penalty = 0.0 if rng.below(5) == 0 else Float64(rng.below(10)) * 75.0
        var pick = rng.below(5)
        if pick == 0:
            o.lines = None
        elif pick == 1:
            o.lines = LineCount.Ragged()
        else:
            o.lines = LineCount.Exactly(1 + rng.below(n + 3))
        var expected = ref_solve_finite(para, widths, o)
        var fresh = solve(para, widths, o)
        assert_true(fresh.is_ok())
        var pooled = solve_with_scratch(para, widths, o, scratch)
        assert_true(pooled.is_ok())
        var tag = "case " + String(cs) + " n=" + String(n)
        assert_layout_bits_eq(fresh.layout, expected, tag)
        assert_layout_bits_eq(pooled.layout, expected, tag)
        if cs % 41 == 0:
            scratch.clear()
        if cs % 53 == 0:
            scratch.clear()
            scratch.shrink_to(16, 4)


def valid_p() -> Paragraph:
    var p = Paragraph(4.0)
    p.push_word(12.0, 2.0, 0)
    p.push_gap(4.0, 1)
    p.push_word(10.0, 2.0, 0)
    p.push_gap(2.0, 1)
    return p^


def mutate(kind: Int, mut p: Paragraph, v: Float64):
    if kind == 0:
        p.widths[0] = v
    elif kind == 1:
        p.widths[2] = v
    elif kind == 2:
        p.characters[0] = v
    elif kind == 3:
        p.characters[1] = v
    elif kind == 4:
        p.inner[2] = v
    elif kind == 5:
        p.gaps[0] = v
    elif kind == 6:
        p.gaps[1] = v
    elif kind == 7:
        p.gaps[2] = v
    elif kind == 8:
        p.opportunities[2] = v
    elif kind == 9:
        p.end_hangs[1] = v
    else:
        p.start_hangs[0] = v


def test_invalid_error_precedence_matches_reference() raises:
    var bad_ps = List[Paragraph]()
    var bads: List[Float64] = [pnan(), pinf(), -pinf()]
    for bi in range(3):
        for k in range(11):
            var p = valid_p()
            mutate(k, p, bads[bi])
            bad_ps.append(p^)
    var p = valid_p()
    p.characters[2] = p.characters[1] - 0.1
    bad_ps.append(p^)
    p = valid_p()
    p.inner[1] = -0.1
    bad_ps.append(p^)
    p = valid_p()
    p.opportunities[2] = 0.0
    bad_ps.append(p^)
    p = valid_p()
    p.end_hangs[0] = -0.01
    bad_ps.append(p^)
    p = valid_p()
    p.set_protrusions([0.0], [0.0, 0.0])
    bad_ps.append(p^)
    p = valid_p()
    p.set_protrusions([0.0, 0.0], [0.0, -1.0])
    bad_ps.append(p^)
    p = valid_p()
    p.widths.clear()
    bad_ps.append(p^)
    p = Paragraph(4.0)
    p.gaps.append(0.0)
    bad_ps.append(p^)
    p = valid_p()
    p.gaps[2] = 1e308
    p.widths[2] = 1e308
    bad_ps.append(p^)
    var bad_all = with_lines(Options(), 0)
    bad_all.shrink = 2.0
    for i in range(len(bad_ps)):
        bad_ps[i].space = 0.0
        assert_true(err_is(solve(bad_ps[i], one(100.0), bad_all), Invalid.Measure), "solve " + String(i))
        var rv = ref_validate(bad_ps[i], one(100.0), bad_all)
        assert_true(rv and rv.value() == Invalid.Measure, "ref " + String(i))
    var zero_space = valid_p()
    zero_space.space = 0.0
    var both = with_lines(Options(), 0)
    both.shrink = pnan()
    assert_true(err_is(solve(zero_space, List[Float64](), both), Invalid.Measure))
    var two: List[Float64] = [100.0, -1.0]
    assert_true(err_is(solve(zero_space, two, both), Invalid.Measure))
    assert_true(err_is(solve(zero_space, one(100.0), both), Invalid.LineCount))
    var oh = Options()
    oh.hanging = 1.5
    assert_true(err_is(solve(zero_space, one(100.0), oh), Invalid.Policy))
    var sps: List[Float64] = [0.0, -1.0, pnan(), pinf()]
    for i in range(4):
        var q = valid_p()
        q.space = sps[i]
        assert_true(err_is(solve(q, one(100.0), Options()), Invalid.Space))
        assert_true(solve(Paragraph(sps[i]), one(100.0), Options()).is_ok())


def test_extreme_floats_and_clear_shrink_invariants() raises:
    var scratch = SolveScratch()
    var opts = Options()
    var extreme = Paragraph(4.0)
    extreme.push_word(1e308, 1.0, 0)
    extreme.push_gap(0.0, 1)
    extreme.push_word(-1e308, 1.0, 0)
    var ws: List[Float64] = [100.0, 50.0]
    assert_layout_bits_eq(
        solve_with_scratch(extreme, ws, opts, scratch).layout, solve(extreme, ws, opts).layout, "1e308"
    )
    var p = Paragraph(4.0)
    for i in range(400):
        p.push_word(10.0, 2.0, 0)
        if i + 1 < 400:
            p.push_gap(4.0, 1)
    var s400 = List[Float64]()
    for _ in range(400):
        s400.append(0.5)
    p.set_protrusions(s400.copy(), s400^)
    p.shrink_to(32)
    assert_equal(p.len(), 400)
    var w_cap = p.widths.capacity()
    var g_cap = p.gaps.capacity()
    assert_true(w_cap >= 401 and g_cap >= 400)
    assert_true(solve_with_scratch(p, one(120.0), opts, scratch).is_ok())
    var sc_before = scratch.cell_capacity()
    var sw_before = scratch.word_capacity()
    assert_true(sc_before >= 401 and sw_before >= 400)
    p.widths[0] = -42.0
    p.clear(3.5)
    assert_true(p.is_empty() and bits_eq(p.get_space(), 3.5) and len(p.widths) == 1)
    assert_true(p.widths[0].to_bits() == 0 and p.characters[0].to_bits() == 0 and p.inner[0].to_bits() == 0)
    assert_true(not p.has_protrusions)
    assert_equal(p.widths.capacity(), w_cap)
    assert_equal(p.gaps.capacity(), g_cap)
    p.shrink_to(32)
    assert_true(p.capacity() <= 32 and len(p.widths) == 1)
    p.shrink_to(0)
    assert_equal(p.capacity(), 0)
    assert_equal(len(p.widths), 1)
    p.push_word(16.0, 2.0, 0)
    var fresh_p = Paragraph(3.5)
    fresh_p.push_word(16.0, 2.0, 0)
    assert_layout_bits_eq(
        solve(p, one(80.0), opts).layout, solve(fresh_p, one(80.0), opts).layout, "after_clear"
    )
    scratch.clear()
    assert_equal(scratch.cell_capacity(), sc_before)
    assert_equal(scratch.word_capacity(), sw_before)
    scratch.shrink_to(64, 16)
    assert_true(scratch.cell_capacity() <= 64 and scratch.word_capacity() <= 16)
    scratch.shrink_to(0, 0)
    assert_equal(scratch.cell_capacity(), 0)
    assert_equal(scratch.word_capacity(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
