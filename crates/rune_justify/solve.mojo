# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-justify/src/solve.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The fitting pass: each candidate line's spacing and cost, and the dynamic program
over break points that picks a paragraph's breaks together."""
from std.math import isfinite, inf
from std.memory import bitcast
from rune_justify.lib import (
    Ending,
    Invalid,
    Layout,
    Line,
    LineCount,
    Mode,
    Options,
    Paragraph,
    SolveResult,
    line_count_eq,
    _shrink_f64,
    _shrink_int,
    _fmin,
    _fmax,
)

comptime F64_MAX = Float64.max_finite
comptime CUBE_ROOT_2 = 1.2599210498948732


def _inf() -> Float64:
    return inf[DType.float64]()


def _bits(v: Float64) -> UInt64:
    return UInt64(v.to_bits())


def _f64_from_bits(b: UInt64) -> Float64:
    return bitcast[DType.float64, 1](b)


struct SolveScratch(Copyable):
    """Reusable working buffers for `solve_with_scratch`."""

    var costs: List[Float64]
    var previous: List[Int]
    var reachable: List[Int]
    var openings: List[Float64]
    var hangings: List[Float64]

    def __init__(out self):
        self.costs = List[Float64]()
        self.previous = List[Int]()
        self.reachable = List[Int]()
        self.openings = List[Float64]()
        self.hangings = List[Float64]()

    def clear(mut self):
        self.costs.clear()
        self.previous.clear()
        self.reachable.clear()
        self.openings.clear()
        self.hangings.clear()

    def shrink_to(mut self, max_cells: Int, max_words: Int):
        _shrink_f64(self.costs, max_cells)
        _shrink_int(self.previous, max_cells)
        _shrink_int(self.reachable, max_words)
        _shrink_f64(self.openings, max_words)
        _shrink_f64(self.hangings, max_words)

    def cell_capacity(self) -> Int:
        return max(self.costs.capacity(), self.previous.capacity())

    def word_capacity(self) -> Int:
        return max(self.reachable.capacity(), max(self.openings.capacity(), self.hangings.capacity()))


def cube(v: Float64) -> Float64:
    return v * v * v


def sign(v: Float64) -> Float64:
    """`Math.sign`: zero stays zero."""
    if v > 0.0:
        return 1.0
    if v < 0.0:
        return -1.0
    return 0.0


def max_line_cost(words: Int) -> Float64:
    return F64_MAX / (Float64(words + 2) * 2.0)


def overflow_cost(residual: Float64, mode: Mode) -> Float64:
    match mode:
        case Mode.Balanced:
            return 1e6 + residual * residual * 1e4
        case Mode.Strict:
            return 1e4 + residual * residual * 100.0


def clamp_finite(v: Float64) -> Float64:
    if v > F64_MAX:
        return F64_MAX
    if v < -F64_MAX:
        return -F64_MAX
    return v


def _clamp(v: Float64, lo: Float64, hi: Float64) -> Float64:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def space_flex_budget(gaps: Float64, space: Float64, flex: Float64) -> Float64:
    if gaps <= 0.0 or space <= 0.0 or flex <= 0.0:
        return 0.0
    var total = gaps * (space * flex)
    if total == 0.0:
        return gaps * space * flex
    return total


@fieldwise_init
struct Scaled(Copyable, ImplicitlyCopyable):
    """Non-negative real `m * 2^e` with `m == 0.0` (and `e == 0`) or `m` in `[1.0, 2.0)`."""

    var m: Float64
    var e: Int

    @staticmethod
    def zero() -> Scaled:
        return Scaled(0.0, 0)

    @staticmethod
    def from_f64(v: Float64) -> Scaled:
        if v == 0.0:
            return Scaled.zero()
        var bits = _bits(v)
        var raw_exp = Int((bits >> 52) & 0x7FF)
        if raw_exp == 0:
            # Subnormal: multiply by 2^54 (exact power of two) to normalize into normal range.
            var norm = _bits(v * _f64_from_bits(0x4350000000000000))
            var e = Int((norm >> 52) & 0x7FF) - 1023 - 54
            var m = _f64_from_bits((norm & 0x000FFFFFFFFFFFFF) | 0x3FF0000000000000)
            return Scaled(m, e)
        var e = raw_exp - 1023
        var m = _f64_from_bits((bits & 0x000FFFFFFFFFFFFF) | 0x3FF0000000000000)
        return Scaled(m, e)

    @staticmethod
    def norm(m0: Float64, e0: Int) -> Scaled:
        var m = m0
        var e = e0
        if m == 0.0:
            return Scaled.zero()
        if m >= 2.0:
            m *= 0.5
            e += 1
        elif m < 1.0:
            m *= 2.0
            e -= 1
        return Scaled(m, e)

    def times(self, rhs: Scaled) -> Scaled:
        if self.m == 0.0 or rhs.m == 0.0:
            return Scaled.zero()
        return Scaled.norm(self.m * rhs.m, self.e + rhs.e)

    def plus(self, rhs: Scaled) -> Scaled:
        if self.m == 0.0:
            return rhs
        if rhs.m == 0.0:
            return self
        var hi = self if self.e >= rhs.e else rhs
        var lo = rhs if self.e >= rhs.e else self
        var shift = hi.e - lo.e
        if shift > 60:
            return hi
        var scale = _f64_from_bits(UInt64(1023 - shift) << 52)
        return Scaled.norm(hi.m + lo.m * scale, hi.e)

    def over(self, rhs: Scaled) -> Scaled:
        if self.m == 0.0 or rhs.m == 0.0:
            return Scaled.zero()
        return Scaled.norm(self.m / rhs.m, self.e - rhs.e)

    def at_most(self, rhs: Scaled) -> Bool:
        if self.m == 0.0:
            return True
        if rhs.m == 0.0:
            return False
        return self.e < rhs.e or (self.e == rhs.e and self.m <= rhs.m)

    def min(self, rhs: Scaled) -> Scaled:
        return self if self.at_most(rhs) else rhs

    def max(self, rhs: Scaled) -> Scaled:
        return rhs if self.at_most(rhs) else self

    def to_f64(self) -> Float64:
        if self.m == 0.0 or self.e < -1075:
            return 0.0
        if self.e > 1023:
            return F64_MAX
        if self.e >= -1022:
            var bits = (_bits(self.m) & 0x000FFFFFFFFFFFFF) | (UInt64(self.e + 1023) << 52)
            return _f64_from_bits(bits)
        # Subnormal range -1075..=-1023: scale by 2^(e + 54) (normal) then 2^-54.
        var scaled = self.m * _f64_from_bits(UInt64(self.e + 1023 + 54) << 52)
        return scaled * _f64_from_bits(0x3C90000000000000)


def scaled_capacity(gaps: Float64, space: Float64, flex: Float64, chars: Float64, tracking: Float64) -> Scaled:
    var sp = Scaled.from_f64(gaps).times(Scaled.from_f64(space)).times(Scaled.from_f64(flex))
    var tr = Scaled.from_f64(chars).times(Scaled.from_f64(tracking))
    return sp.plus(tr)


@fieldwise_init
struct Fits(Copyable, ImplicitlyCopyable):
    """A downward-monotone predicate (a Rust closure in the original).

    kind 0 (`cap_scaled_term`): `v * a` and `b + v * a` are finite.
    kind 1 (`finish`'s `set_fits`): `v * a` finite, `b + v * a` finite, and `+ c` finite.
    """

    var kind: Int
    var a: Float64
    var b: Float64
    var c: Float64

    def call(self, v: Float64) -> Bool:
        var prod = v * self.a
        if not isfinite(prod):
            return False
        if self.kind == 0:
            return isfinite(self.b + prod)
        var mid = self.b + prod
        return isfinite(mid) and isfinite(mid + self.c)


def bisect_toward_zero(candidate: Float64, fits: Fits) -> Float64:
    """The finite value closest to `candidate` between 0.0 and `candidate` satisfying `fits`,
    by IEEE-754 bit-level binary search."""
    if not isfinite(candidate) or candidate == 0.0:
        return 0.0
    if fits.call(candidate):
        return candidate
    if not fits.call(0.0):
        return 0.0
    var dir = Float64(1.0) if candidate > 0.0 else Float64(-1.0)
    var lo: UInt64 = 0
    var hi: UInt64 = _bits(abs(candidate))
    while lo < hi:
        var mid = lo + (hi - lo + 1) // 2
        if fits.call(dir * _f64_from_bits(mid)):
            lo = mid
        else:
            hi = mid - 1
    if lo == 0:
        return 0.0
    return dir * _f64_from_bits(lo)


def cap_scaled_term(val: Float64, count: Float64, base: Float64) -> Float64:
    if count <= 0.0 or val == 0.0:
        return val
    return bisect_toward_zero(val, Fits(0, count, base, 0.0))


def validate(p: Paragraph, measure: List[Float64], o: Options) -> Optional[Invalid]:
    if len(measure) == 0:
        return Invalid.Measure
    for i in range(len(measure)):
        var w = measure[i]
        if not isfinite(w) or w <= 0.0:
            return Invalid.Measure
    var n = p.len()
    var m = len(p.gaps)
    var gaps_ok: Bool
    if n == 0:
        gaps_ok = m == 0 and len(p.opportunities) == 0
    else:
        gaps_ok = (m == n or m == n + 1) and len(p.opportunities) == m
    var lengths_ok = (
        len(p.widths) == n + 1
        and len(p.characters) == n + 1
        and len(p.inner) == n + 1
        and len(p.end_hangs) == n
        and len(p.start_hangs) == n
        and gaps_ok
        and (not p.has_protrusions or len(p.start_protrusions) == n)
        and (not p.has_protrusions or len(p.end_protrusions) == n)
    )
    if not lengths_ok:
        return Invalid.Measure
    var w0 = p.widths[0]
    var c_prev = p.characters[0]
    var in_prev = p.inner[0]
    if not isfinite(w0) or not isfinite(c_prev) or not isfinite(in_prev):
        return Invalid.Measure
    var width_lo = w0
    var width_hi = w0
    var gap_lo = Float64(0.0)
    var gap_hi = Float64(0.0)
    var opp_prev = Float64(0.0)
    if m > 0:
        var g0 = p.gaps[0]
        var o0 = p.opportunities[0]
        if not isfinite(g0) or not isfinite(o0):
            return Invalid.Measure
        gap_lo = g0
        gap_hi = g0
        opp_prev = o0
    for i in range(n):
        var w = p.widths[i + 1]
        var c = p.characters[i + 1]
        var inn = p.inner[i + 1]
        var eh = p.end_hangs[i]
        var sh = p.start_hangs[i]
        if (
            not isfinite(w)
            or not isfinite(c)
            or c < c_prev
            or not isfinite(inn)
            or inn < in_prev
            or not isfinite(eh)
            or eh < 0.0
            or not isfinite(sh)
            or sh < 0.0
        ):
            return Invalid.Measure
        if p.has_protrusions:
            var a = p.start_protrusions[i]
            var b = p.end_protrusions[i]
            if not isfinite(a) or a < 0.0 or not isfinite(b) or b < 0.0:
                return Invalid.Measure
        width_lo = _fmin(width_lo, w)
        width_hi = _fmax(width_hi, w)
        c_prev = c
        in_prev = inn
        if i > 0:
            var g = p.gaps[i]
            var opp = p.opportunities[i]
            if not isfinite(g) or not isfinite(opp) or opp < opp_prev:
                return Invalid.Measure
            gap_lo = _fmin(gap_lo, g)
            gap_hi = _fmax(gap_hi, g)
            opp_prev = opp
    if m > n:
        var g = p.gaps[n]
        var opp = p.opportunities[n]
        if not isfinite(g) or not isfinite(opp) or opp < opp_prev:
            return Invalid.Measure
        gap_lo = _fmin(gap_lo, g)
        gap_hi = _fmax(gap_hi, g)
    var width_span = width_hi - width_lo
    var gap_span = gap_hi - gap_lo
    var opp_lo = Float64(0.0)
    var opp_hi = Float64(0.0)
    if m > 0:
        opp_lo = p.opportunities[0]
        opp_hi = p.opportunities[m - 1]
    var inner_lo = p.inner[0]
    var inner_hi = p.inner[n]
    var char_lo = p.characters[0]
    var char_hi = p.characters[n]
    var nf = Float64(n)
    if (
        not isfinite(width_span)
        or not isfinite(gap_span)
        or not isfinite(width_span + gap_span)
        or not isfinite(width_span + gap_hi - gap_lo)
        or not isfinite(-width_span + gap_lo - gap_hi)
        or not isfinite(opp_hi - opp_lo)
        or not isfinite(opp_hi + inner_hi)
        or not isfinite(opp_hi - opp_lo + inner_hi - inner_lo)
        or not isfinite(char_hi - char_lo + nf)
        or not isfinite(char_hi + nf)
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
        o.stretch,
        o.shrink,
        o.tracking,
        o.compression_penalty,
        o.emergency_stretch,
        o.hanging,
        o.opening,
        o.protrusion,
        o.adjacent_penalty,
        o.last_line,
        o.widow_penalty,
    ]
    for i in range(len(numeric)):
        if not isfinite(numeric[i]) or numeric[i] < 0.0:
            return Invalid.Policy
    var fractions: List[Float64] = [o.shrink, o.last_line, o.hanging, o.opening, o.protrusion]
    for i in range(len(fractions)):
        if fractions[i] > 1.0:
            return Invalid.Policy
    if not p.is_empty() and not (p.space > 0.0 and isfinite(p.space)):
        return Invalid.Space
    return None


def _fitness_of(unbounded: Float64) -> Int:
    if unbounded < -0.5:
        return 0
    if unbounded <= 0.5:
        return 1
    if unbounded <= 1.0:
        return 2
    return 3


def fit(
    p: Paragraph,
    o: Options,
    openings: List[Float64],
    hangings: List[Float64],
    max_cost: Float64,
    start: Int,
    end: Int,
    width: Float64,
    emergency: Bool,
    mut out: Line,
):
    """Scores the line of words `start..end` set to `width` into `out`."""
    var gaps = p.get_opportunities(start, end)
    var chars = p.get_characters(start, end)
    var natural = p.natural(start, end)
    var last = end == p.len()
    var hanging = hangings[end - 1]
    var opening = openings[start]
    var target = clamp_finite(width + hanging + opening)
    var delta = Float64(0.0) if (last and natural <= target) else clamp_finite(target - natural)
    var flex = o.stretch if delta >= 0.0 else o.shrink
    var space_budget = space_flex_budget(gaps, p.space, flex)
    var track_budget = chars * o.tracking
    var capacity = space_budget + track_budget
    var s = sign(delta)
    var ratio = Float64(0.0)
    var word_spacing = Float64(0.0)
    var tracking = Float64(0.0)
    var residual = Float64(0.0)
    var unbounded = Float64(0.0)
    if delta == 0.0:
        pass
    elif capacity == 0.0:
        residual = delta
        unbounded = s * _inf()
    elif isfinite(capacity):
        ratio = _fmin(abs(delta) / capacity, 1.0)
        word_spacing = clamp_finite(s * ratio * space_budget / gaps) if gaps > 0.0 else 0.0
        tracking = s * ratio * o.tracking
        residual = delta - s * ratio * capacity
        unbounded = delta / capacity
    else:
        var abs_delta_s = Scaled.from_f64(abs(delta))
        var per_gap_s = Scaled.from_f64(p.space).times(Scaled.from_f64(flex))
        var track_s = Scaled.from_f64(o.tracking)
        var cap_s = Scaled.from_f64(gaps).times(per_gap_s).plus(Scaled.from_f64(chars).times(track_s))
        var max_ws = clamp_finite(p.space * flex)
        if cap_s.m == 0.0:
            residual = delta
            unbounded = s * _inf()
        elif abs_delta_s.at_most(cap_s):
            var ratio_s = abs_delta_s.over(cap_s)
            ratio = _fmin(ratio_s.to_f64(), 1.0)
            word_spacing = _clamp(s * ratio_s.times(per_gap_s).to_f64(), -max_ws, max_ws) if gaps > 0.0 else 0.0
            tracking = _clamp(s * ratio_s.times(track_s).to_f64(), -o.tracking, o.tracking) if chars > 0.0 else 0.0
            residual = 0.0
            unbounded = s * ratio
        else:
            var raw_unbounded = abs_delta_s.over(cap_s)
            unbounded = s * (_inf() if raw_unbounded.e > 1023 else raw_unbounded.to_f64())
            word_spacing = s * max_ws if gaps > 0.0 else 0.0
            tracking = s * o.tracking if chars > 0.0 else 0.0
            var sp_term = clamp_finite(word_spacing * gaps) if gaps > 0.0 else 0.0
            var tr_term = clamp_finite(tracking * chars) if chars > 0.0 else 0.0
            ratio = 1.0
            residual = clamp_finite(delta - sp_term - tr_term)
    # Keep `Line.set_width` and every intermediate term strictly finite, spilling any
    # excess into `residual`.
    var capped_ws = cap_scaled_term(word_spacing, gaps, natural)
    var capped_tr = cap_scaled_term(tracking, chars, natural + capped_ws * gaps)
    if capped_ws != word_spacing or capped_tr != tracking:
        residual = clamp_finite(delta - capped_ws * gaps - capped_tr * chars)
        word_spacing = capped_ws
        tracking = capped_tr
    # Price preferred-limit strain.
    var strain: Float64
    if emergency and delta > 0.0:
        var extra = _fmin(width * o.emergency_stretch, gaps * p.space)
        var denom = _fmax(p.space, capacity + extra)
        var r: Float64
        if isfinite(denom):
            r = delta / denom
        else:
            var extra_s = Scaled.from_f64(width).times(Scaled.from_f64(o.emergency_stretch)).min(
                Scaled.from_f64(gaps).times(Scaled.from_f64(p.space))
            )
            var denom_s = scaled_capacity(gaps, p.space, flex, chars, o.tracking).plus(extra_s).max(
                Scaled.from_f64(p.space)
            )
            r = Scaled.from_f64(delta).over(denom_s).to_f64()
        strain = 100.0 * cube(r)
    elif o.mode == Mode.Balanced:
        var denom = _fmax(_fmax(capacity, gaps * p.space), p.space)
        var extra: Float64
        if residual == 0.0:
            extra = 0.0
        elif isfinite(denom):
            extra = abs(residual) / denom
        else:
            var denom_s = (
                scaled_capacity(gaps, p.space, flex, chars, o.tracking)
                .max(Scaled.from_f64(gaps).times(Scaled.from_f64(p.space)))
                .max(Scaled.from_f64(p.space))
            )
            extra = Scaled.from_f64(abs(residual)).over(denom_s).to_f64()
        strain = 100.0 * cube(ratio + extra)
    else:
        strain = cube(ratio) * 100.0
    var missing = _fmax(clamp_finite(o.last_line * width - natural), 0.0)
    var ending = Float64(0.0)
    if last and start > 0 and o.widow_penalty > 0.0 and missing > 0.0:
        match o.ending:
            case Ending.Fit:
                var stretch_budget = space_budget if delta >= 0.0 else space_flex_budget(gaps, p.space, o.stretch)
                var denom = _fmax(p.space, stretch_budget + track_budget)
                var rr: Float64
                if isfinite(denom):
                    rr = missing / denom
                else:
                    var denom_s = scaled_capacity(gaps, p.space, o.stretch, chars, o.tracking).max(
                        Scaled.from_f64(p.space)
                    )
                    rr = Scaled.from_f64(missing).over(denom_s).to_f64()
                ending = o.widow_penalty / 300.0 * _fmin(100.0 * cube(rr), 10000.0)
            case Ending.Soft:
                if width > 0.0:
                    var rr = missing / width
                    ending = o.widow_penalty * (rr * rr)
                else:
                    ending = 0.0
    out = Line(
        start=start,
        end=end,
        width=width,
        natural=natural,
        word_spacing=word_spacing,
        tracking=tracking,
        hanging=hanging,
        opening=opening,
        residual=residual,
        relaxed=False,
        cost=0.0,
        last=last,
        fitness=_fitness_of(unbounded),
    )
    finish(out, p, o)
    var remaining = out.residual
    var failure = Float64(0.0)
    if abs(remaining) > 0.01:
        failure = overflow_cost(remaining, o.mode if remaining < 0.0 else Mode.Strict)
    var weighted_strain: Float64
    if delta < 0.0:
        weighted_strain = 0.0 if o.compression_penalty == 0.0 else strain * o.compression_penalty
    else:
        weighted_strain = strain
    out.cost = _fmin(1.0 + weighted_strain + failure + ending, max_cost)
    if (
        o.mode == Mode.Balanced
        and o.emergency_stretch > 0.0
        and not emergency
        and (delta > capacity * CUBE_ROOT_2 + 0.01 or abs(remaining) > 0.01)
    ):
        out.cost = _inf()


def finish(mut line: Line, p: Paragraph, o: Options):
    """Finishes a candidate before it's scored: spaces open to complete a line, or close
    only within the shrink limit."""
    var gaps = p.get_opportunities(line.start, line.end)
    if o.mode == Mode.Strict or gaps <= 0.0 or line.residual == 0.0:
        return
    var min_spacing = clamp_finite(-p.space * o.shrink)
    var step = line.residual / gaps
    var spacing: Float64
    if isfinite(step):
        spacing = _clamp(line.word_spacing + step, min_spacing, F64_MAX)
    elif step > 0.0:
        spacing = F64_MAX
    else:
        spacing = min_spacing
    var natural = line.natural
    var tr_term = line.tracking * p.get_characters(line.start, line.end)
    var fits = Fits(1, gaps, natural, tr_term)
    if fits.call(spacing):
        pass
    elif fits.call(0.0):
        spacing = bisect_toward_zero(spacing, fits)
    else:
        spacing = line.word_spacing
    var adjustment = spacing - line.word_spacing
    line.relaxed = abs(adjustment) > 1e-9
    var consumed = adjustment * gaps
    if isfinite(consumed):
        line.residual = clamp_finite(line.residual - consumed)
    else:
        line.residual = clamp_finite(line.residual - spacing * gaps + line.word_spacing * gaps)
    if abs(line.residual) < 1e-9:
        line.residual = 0.0
    line.word_spacing = spacing


struct Shape(Copyable):
    """The search state per break: which measure the next line takes times the finished
    line's fitness class."""

    var widths: List[Float64]
    var fitnesses: Int
    var lines: Int
    var states: Int
    var origin: Int
    var open: Int
    var finals_from: Int
    var finals: Int
    var widest: Float64

    def __init__(out self, var widths: List[Float64], o: Options, target: Int):
        self.fitnesses = 4 if o.adjacent_penalty != 0.0 else 1
        self.lines = target + 1 if target > 0 else len(widths)
        self.states = self.fitnesses * self.lines
        self.origin = 1 if self.fitnesses == 4 else 0
        self.open = target if target > 0 else self.lines
        self.finals_from = target * self.fitnesses
        self.finals = self.fitnesses if target > 0 else self.fitnesses * self.lines
        var widest = Float64(0.0)
        for i in range(len(widths)):
            widest = _fmax(widest, widths[i])
        self.widest = widest
        self.widths = widths^

    def width(self, l: Int) -> Float64:
        return self.widths[min(l, len(self.widths) - 1)]

    def next(self, l: Int) -> Int:
        return min(l + 1, self.lines - 1)


def target_lines(p: Paragraph, widths: List[Float64], o: Options) -> Int:
    """The requested line count, or 0 for none or one the paragraph's breaks can't fill."""
    var n = p.len()
    var lines = 0
    if o.lines:
        match o.lines.value():
            case LineCount.Exactly(k):
                lines = k
            case LineCount.Ragged():
                var start = 0
                while start < n:
                    var end = start + 1
                    while end < n and p.natural(start, end + 1) <= widths[min(lines, len(widths) - 1)]:
                        end += 1
                    lines += 1
                    start = end
    return lines if lines <= n else 0


def any_finite(costs: List[Float64], from_: Int, count: Int) -> Bool:
    for i in range(from_, from_ + count):
        if costs[i] != _inf():
            return True
    return False


def cheapest(costs: List[Float64], from_: Int, count: Int) -> Int:
    var best = from_
    for i in range(from_ + 1, from_ + count):
        if costs[i] < costs[best]:
            best = i
    return best


def solve(p: Paragraph, measure: List[Float64], o: Options) -> SolveResult:
    """The paragraph's best breaks at `measure`: one width, or one per line with the last
    repeating."""
    var scratch = SolveScratch()
    return solve_with_scratch(p, measure, o, scratch)


def _resize_f64(mut v: List[Float64], n: Int, fill: Float64):
    v.clear()
    if v.capacity() < n:
        v.reserve(n)
    v.resize(n, fill)


def _resize_int(mut v: List[Int], n: Int, fill: Int):
    v.clear()
    if v.capacity() < n:
        v.reserve(n)
    v.resize(n, fill)


def solve_with_scratch(p: Paragraph, measure: List[Float64], o: Options, mut scratch: SolveScratch) -> SolveResult:
    """Like `solve`, reusing working allocations inside `scratch`."""
    var invalid = validate(p, measure, o)
    if invalid:
        return SolveResult(invalid.value())
    var n = p.len()
    var cap_lines = n
    if o.lines:
        match o.lines.value():
            case LineCount.Exactly(k):
                if k <= n:
                    cap_lines = k
            case LineCount.Ragged():
                pass
    var wcount = min(len(measure), max(cap_lines, 1))
    var widths = List[Float64](capacity=wcount)
    for i in range(wcount):
        widths.append(measure[i])
    var s = Shape(widths^, o, target_lines(p, measure_prefix(measure, wcount), o))
    var cells = (n + 1) * s.states
    var max_cost = max_line_cost(n)
    var adjacent_penalty = _fmin(o.adjacent_penalty, max_cost)
    _resize_f64(scratch.costs, cells, _inf())
    _resize_int(scratch.previous, cells, 0)
    _resize_int(scratch.reachable, n + 1, 0)
    scratch.openings.clear()
    scratch.hangings.clear()
    if scratch.openings.capacity() < n:
        scratch.openings.reserve(n)
    if scratch.hangings.capacity() < n:
        scratch.hangings.reserve(n)
    var max_opening = Float64(0.0)
    var monotone = True
    for i in range(n):
        var opening: Float64
        if p.has_protrusions:
            opening = p.start_protrusions[i] * o.protrusion
        else:
            opening = p.start_hangs[i] * o.opening
        var end_pro = p.end_protrusions[i] if p.has_protrusions else 0.0
        var hanging = _fmax(p.end_hangs[i] * o.hanging, end_pro * o.protrusion)
        scratch.openings.append(opening)
        scratch.hangings.append(hanging)
        max_opening = _fmax(max_opening, opening)
        if monotone:
            monotone = _compressed(
                p,
                o,
                p.widths[i + 1] - p.widths[i],
                p.inner[i + 1] - p.inner[i],
                p.characters[i + 1] - p.characters[i],
            ) and (
                i == 0
                or _compressed(
                    p, o, p.gaps[i] - p.gaps[i - 1], p.opportunities[i] - p.opportunities[i - 1], 1.0
                )
            )
    var candidates = 0
    var candidate = Line()
    var emergency = False
    var balanced_first = o.mode == Mode.Balanced and o.emergency_stretch > 0.0
    for pass_ in range(2):
        emergency = pass_ == 1
        if pass_ > 0:
            for i in range(len(scratch.costs)):
                scratch.costs[i] = _inf()
        scratch.costs[s.origin] = 0.0
        var count = 1
        scratch.reachable[0] = 0
        for end in range(1, n + 1):
            var row = end * s.states
            var tight_hi = min(end, s.lines - 1)
            var infinite_tight_lines = tight_hi
            var tight_cache = _inf()
            var tight_dirty = False
            for ri in range(count):
                var index = count - 1 - ri
                var start = scratch.reachable[index]
                var fitted = False
                for l in range(s.open):
                    var base = start * s.states + l * s.fitnesses
                    if not any_finite(scratch.costs, base, s.fitnesses):
                        continue
                    fit(p, o, scratch.openings, scratch.hangings, max_cost, start, end, s.width(l), emergency, candidate)
                    fitted = True
                    candidates += 1
                    var next_l = s.next(l)
                    var target_fit = candidate.fitness if s.fitnesses == 4 else 0
                    var target = row + next_l * s.fitnesses + target_fit
                    var track_tight = s.lines > 1 and target_fit == 0 and next_l <= tight_hi
                    for fitness in range(s.fitnesses):
                        var source = base + fitness
                        var jump = start > 0 and abs(fitness - candidate.fitness) > 1
                        var cost = scratch.costs[source] + candidate.cost + (adjacent_penalty if jump else 0.0)
                        var prev = scratch.costs[target]
                        if cost < prev:
                            scratch.costs[target] = cost
                            scratch.previous[target] = source
                            if track_tight:
                                if prev == _inf():
                                    infinite_tight_lines -= 1
                                if prev >= tight_cache:
                                    tight_dirty = True
                if not fitted:
                    continue
                var bound = candidate.residual + (s.widest - candidate.width) + max_opening - candidate.opening
                if monotone and bound < -0.01:
                    if not emergency and balanced_first:
                        break
                    var tight: Float64
                    if s.lines == 1:
                        tight = scratch.costs[row]
                    elif infinite_tight_lines > 0:
                        tight = _inf()
                    else:
                        if tight_dirty:
                            var max_t = Float64(0.0)
                            for tl in range(1, tight_hi + 1):
                                max_t = _fmax(max_t, scratch.costs[row + tl * s.fitnesses])
                            tight_cache = max_t
                            tight_dirty = False
                        tight = tight_cache
                    if _fmin(1.0 + overflow_cost(bound, o.mode), max_cost) >= tight:
                        break
            if any_finite(scratch.costs, row, s.states):
                scratch.reachable[count] = end
                count += 1
        if any_finite(scratch.costs, n * s.states + s.finals_from, s.finals):
            break
    var terminal = cheapest(scratch.costs, n * s.states + s.finals_from, s.finals)
    var lines = List[Line]()
    var slot = terminal
    while slot >= s.states:
        var source = scratch.previous[slot]
        var start = source // s.states
        var end = slot // s.states
        var line = Line()
        fit(p, o, scratch.openings, scratch.hangings, max_cost, start, end, s.width(source % s.states // s.fitnesses), emergency, line)
        if start > 0 and abs((source % s.fitnesses) - line.fitness) > 1:
            line.cost += adjacent_penalty
        lines.append(line^)
        slot = source
    lines.reverse()
    return SolveResult(Layout(lines^, scratch.costs[terminal], candidates))


def measure_prefix(measure: List[Float64], count: Int) -> List[Float64]:
    var out = List[Float64](capacity=count)
    for i in range(count):
        out.append(measure[i])
    return out^


def _compressed(p: Paragraph, o: Options, width: Float64, spaces: Float64, chars: Float64) -> Bool:
    """A longer candidate must never be narrower at maximum compression."""
    return width - space_flex_budget(spaces, p.space, o.shrink) >= chars * o.tracking
