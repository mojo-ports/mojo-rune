# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-justify/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Justice's own oracle tests, ported: every solve must match the exhaustive optimum over
all partitions, computed here with no pruning, prefix sums or dynamic programming."""
from std.math import isfinite
from std.testing import assert_true, assert_equal, TestSuite
from rune_justify.lib import Paragraph, Options, Mode, Ending, LineCount, Layout, Line, Invalid, SolveResult
from rune_justify.solve import solve
from rune_justify.tests.test_common import *

comptime SUFFIX: String = ".,;:!?…’”'\""
comptime QUOTE: String = "“‘\"'«‹"


def in_set(c: String, set: String) -> Bool:
    for s in set.codepoint_slices():
        if String(s) == c:
            return True
    return False


def chars_of(s: String) -> List[String]:
    var out = List[String]()
    for c in s.codepoint_slices():
        out.append(String(c))
    return out^


def visit(
    w: List[String],
    p: Paragraph,
    widths: List[Float64],
    o: Options,
    emergency: Bool,
    count: Int,
    start: Int,
    total: Float64,
    previous: Int,
    line: Int,
    mut best: Float64,
):
    if start == len(w):
        if count < 0 or count == line:
            best = min(best, total)
        return
    var width = widths[min(line, len(widths) - 1)]
    for end in range(start + 1, len(w) + 1):
        var text = join_words(w, start, end)
        var natural = measure(text)
        var cs = chars_of(text)
        var k = len(cs)
        while k > 0 and in_set(cs[k - 1], SUFFIX):
            k -= 1
        var suffix = String()
        for j in range(k, len(cs)):
            suffix += cs[j]
        var quote = String()
        if len(cs) > 0 and in_set(cs[0], QUOTE):
            quote = cs[0]
        var opening: Float64
        if p.has_protrusions:
            opening = p.start_protrusions[start] * o.protrusion
        else:
            opening = measure(quote) * o.opening
        var end_pro = p.end_protrusions[end - 1] if p.has_protrusions else 0.0
        var target = width + max(measure(suffix) * o.hanging, end_pro * o.protrusion) + opening
        var delta = Float64(0.0) if (end == len(w) and natural <= target) else target - natural
        var gaps = Float64(end - start - 1)
        var chars = Float64(len(cs))
        var capacity = gaps * p.space * (o.shrink if delta < 0.0 else o.stretch) + chars * o.tracking
        var ratio = min(abs(delta) / capacity, 1.0) if capacity != 0.0 else 0.0
        var signed: Float64
        if capacity != 0.0:
            signed = delta / capacity
        elif delta == 0.0:
            signed = 0.0
        else:
            signed = (1.0 if delta > 0.0 else -1.0) * pinf()
        var fitness = 0 if signed < -0.5 else (1 if signed <= 0.5 else (2 if signed <= 1.0 else 3))
        var sgn = Float64(1.0) if delta > 0.0 else (Float64(-1.0) if delta < 0.0 else Float64(0.0))
        var residual = delta - sgn * ratio * capacity
        var cost = 1.0 + 100.0 * ratio * ratio * ratio
        if o.mode == Mode.Balanced:
            var q = ratio + abs(residual) / max(max(capacity, gaps * p.space), p.space)
            cost = 1.0 + 100.0 * q * q * q
            if gaps > 0.0:
                var before = sgn * ratio * p.space * (o.shrink if delta < 0.0 else o.stretch)
                var after = max(-p.space * o.shrink, before + residual / gaps)
                residual -= (after - before) * gaps
        if emergency and delta > 0.0:
            var extra = min(width * o.emergency_stretch, gaps * p.space)
            var q = delta / max(p.space, capacity + extra)
            cost = 1.0 + 100.0 * q * q * q
        if o.mode == Mode.Balanced and o.emergency_stretch > 0.0 and not emergency and (
            delta > capacity * 1.2599210498948732 + 0.01 or abs(residual) > 0.01
        ):
            continue
        if delta < 0.0:
            cost = 1.0 + (cost - 1.0) * o.compression_penalty
        if abs(residual) > 0.01:
            if o.mode == Mode.Balanced and residual < 0.0:
                cost += 1e6 + 1e4 * residual * residual
            else:
                cost += 10000.0 + 100.0 * residual * residual
        if end == len(w) and start > 0:
            var deficit = max(width * o.last_line - natural, 0.0)
            var flex = gaps * p.space * o.stretch + chars * o.tracking
            if o.ending == Ending.Soft:
                var q = deficit / width
                cost += o.widow_penalty * (q * q)
            else:
                var q = deficit / max(p.space, flex)
                cost += o.widow_penalty / 300.0 * min(100.0 * q * q * q, 10000.0)
        if start > 0 and abs(fitness - previous) > 1:
            cost += o.adjacent_penalty
        visit(w, p, widths, o, emergency, count, end, total + cost, fitness, line + 1, best)


def exhaustive(w: List[String], p: Paragraph, widths: List[Float64], o: Options, count: Int) -> Float64:
    var best = pinf()
    visit(w, p, widths, o, False, count, 0, 0.0, 1, 0, best)
    if best == pinf():
        visit(w, p, widths, o, True, count, 0, 0.0, 1, 0, best)
    return best


def random_text(mut r: Lcg, min_: Int, spread: Int, longest: Int, quotes: Bool, ends: List[String]) -> String:
    var n = min_ + r.below(spread)
    var out = String()
    for i in range(n):
        var quote = String()
        if quotes and r.next() < 0.2:
            quote = "“"
        var word = String("w") * (1 + r.below(longest))
        var end = ends[r.below(len(ends))]
        if i > 0:
            out += " "
        out += quote + word + end
    return out^


def test_matches_the_exhaustive_optimum_across_widths_limits_and_impossible_fits() raises:
    var r = Lcg(42)
    var ends: List[String] = ["", "", ".", ",", ".”"]
    for i in range(500):
        var text = random_text(r, 2, 8, 14, True, ends)
        var w = words(text)
        var p = Paragraph.from_text(text, measure)
        if i % 3 == 0:
            var a = List[Float64]()
            var b = List[Float64]()
            for k in range(len(w)):
                a.append(Float64(k % 3) * 1.7)
                b.append(Float64(k % 2) * 2.1)
            p.set_protrusions(a^, b^)
        var width = 20.0 + Float64(r.below(300))
        var o = Options()
        o.mode = Mode.Strict
        o.ending = Ending.Soft if i % 2 == 1 else Ending.Fit
        o.emergency_stretch = r.next() * 0.2 if i % 3 != 0 else 0.0
        o.opening = r.next()
        o.stretch = r.next() * 2.0
        o.shrink = r.next()
        o.tracking = 10.0 if i % 10 == 0 else r.next()
        o.compression_penalty = r.next() * 4.0
        o.hanging = r.next()
        o.last_line = r.next()
        o.widow_penalty = r.next() * 3000.0
        var modes = [Mode.Strict, Mode.Balanced]
        for mi in range(2):
            var mode = modes[mi]
            var om = with_mode(o, mode)
            var result = solve(p, one(width), om)
            assert_true(result.is_ok())
            close(result.layout.cost, exhaustive(w, p, one(width), om, -1), "case " + String(i))
            assert_equal(all_text(w, result.layout), text)
            for k in range(len(result.layout.lines)):
                var l = result.layout.lines[k]
                assert_true(abs(l.tracking) <= om.tracking + 1e-9)
                assert_true(l.word_spacing >= -p.get_space() * om.shrink - 1e-9)
                if mode == Mode.Strict:
                    assert_true(l.word_spacing <= p.get_space() * om.stretch + 1e-9)
                if not l.last or l.natural > width + l.hanging + l.opening:
                    close(l.set_width(p) + l.residual, width + l.hanging + l.opening, "fills the measure")
                if mode == Mode.Balanced and not l.last and l.end - l.start > 1:
                    assert_true(l.residual <= 1e-9, "a balanced line with spaces never underfills")


def test_matches_the_exhaustive_optimum_for_per_line_measures() raises:
    var r = Lcg(7)
    var ends: List[String] = ["", "", ".", ","]
    for i in range(200):
        var text = random_text(r, 3, 8, 12, True, ends)
        var w = words(text)
        var p = Paragraph.from_text(text, measure)
        var widths = List[Float64]()
        for _ in range(1 + r.below(4)):
            widths.append(30.0 + Float64(r.below(200)))
        var o = Options()
        o.mode = Mode.Strict if i % 2 == 1 else Mode.Balanced
        o.emergency_stretch = r.next() * 0.2 if i % 3 != 0 else 0.0
        o.stretch = r.next() * 2.0
        o.shrink = r.next()
        o.tracking = r.next()
        o.opening = r.next()
        o.hanging = r.next()
        o.last_line = r.next()
        o.widow_penalty = r.next() * 2000.0
        o.adjacent_penalty = 100.0 if i % 4 != 0 else 0.0
        var result = solve(p, widths, o)
        close(result.layout.cost, exhaustive(w, p, widths, o, -1), "case " + String(i))
        for k in range(len(result.layout.lines)):
            assert_equal(result.layout.lines[k].width, widths[min(k, len(widths) - 1)])


def test_finds_the_exhaustive_optimum_with_exactly_the_requested_line_count() raises:
    var r = Lcg(11)
    var ends: List[String] = ["", "", ".", ","]
    for i in range(300):
        var text = random_text(r, 2, 8, 12, False, ends)
        var w = words(text)
        var p = Paragraph.from_text(text, measure)
        var widths = List[Float64]()
        if i % 3 != 0:
            widths.append(30.0 + Float64(r.below(250)))
        else:
            for _ in range(1 + r.below(3)):
                widths.append(30.0 + Float64(r.below(200)))
        var count = 1 + r.below(len(w))
        var o = Options()
        o.mode = Mode.Strict if i % 2 == 1 else Mode.Balanced
        o.emergency_stretch = r.next() * 0.2 if i % 4 != 0 else 0.0
        o.stretch = r.next() * 2.0
        o.shrink = r.next()
        o.tracking = r.next()
        o.last_line = r.next()
        o.adjacent_penalty = 100.0 if i % 5 != 0 else 0.0
        var result = solve(p, widths, with_lines(o, count))
        assert_equal(len(result.layout.lines), count)
        close(result.layout.cost, exhaustive(w, p, widths, o, count), "case " + String(i))


def test_keeps_the_ragged_line_count() raises:
    var text = "Justice picks every break in a paragraph together, so a justified paragraph can need fewer lines than the same text set ragged, which moves everything below it on the page."
    var p = Paragraph.from_text(text, measure)
    var w = words(text)
    var o = Options()
    o.tracking = 0.0
    var width = 320.0
    var free = solve(p, one(width), o)
    var ragged = solve(p, one(width), with_ragged(o))
    var count = 0
    var start = 0
    while start < len(w):
        var end = start + 1
        while end < len(w) and measure(join_words(w, start, end + 1)) <= width:
            end += 1
        count += 1
        start = end
    assert_equal(len(free.layout.lines), count - 1)
    assert_equal(len(ragged.layout.lines), count)
    assert_true(lines_eq(solve(p, one(width), with_lines(o, count)).layout.lines, ragged.layout.lines))
    for k in range(count - 1):
        var l = ragged.layout.lines[k]
        assert_equal(l.residual, 0.0)
        close(l.set_width(p), width + l.hanging + l.opening, "flush")
    assert_true(solve(p, one(width), with_lines(Options(), 1000)) == solve(p, one(width), Options()))


def test_finishes_loose_lines_and_modest_overflow_without_stretching_ragged_endings() raises:
    var o = Options()
    o.tracking = 0.0
    var p = Paragraph.from_text("aaa bbb ccccccc", measure)
    var strict = solve(p, one(70.0), with_mode(o, Mode.Strict))
    var balanced = solve(p, one(70.0), o)
    assert_true(strict.layout.lines[0].residual > 0.0)
    assert_equal(balanced.layout.lines[0].residual, 0.0)
    assert_true(balanced.layout.lines[0].relaxed)
    assert_equal(balanced.layout.lines[len(balanced.layout.lines) - 1].word_spacing, 0.0)
    var tight = Paragraph.from_text("aaa bbb", measure)
    assert_equal(solve(tight, one(50.0), with_mode(o, Mode.Strict)).layout.lines[0].residual, -1.0)
    var o2 = o.copy()
    o2.shrink = 0.5
    var finished = solve(tight, one(50.0), o2).layout.lines[0].copy()
    assert_equal(finished.word_spacing, -2.0)
    assert_equal(finished.residual, 0.0)


def test_reports_unavoidable_overflow_without_losing_a_word() raises:
    var text = "tiny extraordinarilylongword tiny"
    var p = Paragraph.from_text(text, measure)
    var o = Options()
    o.tracking = 0.0
    var result = solve(p, one(40.0), o)
    var any_neg = False
    for i in range(len(result.layout.lines)):
        if result.layout.lines[i].residual < 0.0:
            any_neg = True
    assert_true(any_neg)
    assert_equal(all_text(words(text), result.layout), text)


def test_hangs_a_measured_period() raises:
    var p = Paragraph.from_text("word.", measure)
    var hs: List[Float64] = [0.0, 0.5, 1.0]
    var res = List[Float64]()
    var last_hanging = Float64(0.0)
    for i in range(3):
        var o = Options()
        o.tracking = 0.0
        o.hanging = hs[i]
        var l = solve(p, one(32.0), o).layout.lines[0].copy()
        res.append(l.residual)
        last_hanging = l.hanging
    assert_equal(res[0], -8.0)
    assert_equal(res[1], -4.0)
    assert_equal(res[2], 0.0)
    assert_equal(last_hanging, 8.0)


def test_spaces_inside_a_word_take_the_line_spacing_but_never_break() raises:
    var p = Paragraph(4.0)
    var ws: List[Float64] = [24.0, 20.0, 24.0, 24.0]
    var inn: List[Int] = [0, 1, 0, 0]
    for i in range(4):
        if i > 0:
            p.push_gap(4.0, 1)
        p.push_word(ws[i], ws[i] / 8.0, inn[i])
    var o = Options()
    o.tracking = 0.0
    var result = solve(p, one(80.0), o)
    var first = result.layout.lines[0].copy()
    assert_equal(first.start, 0)
    assert_equal(first.end, 3)
    assert_equal(p.get_opportunities(0, 3), 3.0)
    close(first.set_width(p), 80.0, "flush with the inner space stretched")


def test_handles_empty_paragraphs_and_rejects_invalid_input() raises:
    var p = Paragraph.from_text(" \n\t", measure)
    assert_true(solve(p, one(100.0), Options()) == SolveResult(Layout()))
    var bad: List[Float64] = [0.0, -1.0, pinf(), pnan()]
    for i in range(4):
        assert_true(err_is(solve(p, one(bad[i]), Options()), Invalid.Measure))
    assert_true(err_is(solve(p, List[Float64](), Options()), Invalid.Measure))
    var o = Options()
    o.shrink = 2.0
    assert_true(err_is(solve(p, one(100.0), o), Invalid.Policy))
    o = Options()
    o.tracking = -1.0
    assert_true(err_is(solve(p, one(100.0), o), Invalid.Policy))
    assert_true(err_is(solve(p, one(100.0), with_lines(Options(), 0)), Invalid.LineCount))


def test_default_paragraph_and_empty_or_oob_line_queries_do_not_panic() raises:
    var p = Paragraph()
    assert_equal(p.len(), 0)
    assert_true(p.is_empty())
    assert_equal(p.natural(0, 0), 0.0)
    assert_equal(p.natural(0, 5), 0.0)
    assert_equal(p.natural(3, 1), 0.0)
    assert_equal(p.get_opportunities(0, 0), 0.0)
    assert_equal(p.get_opportunities(2, 9), 0.0)
    assert_equal(Line().set_width(p), 0.0)
    assert_true(solve(p, one(100.0), Options()) == SolveResult(Layout()))

    p.set_end_hang(0, 4.0)
    p.set_start_hang(0, 4.0)
    p.push_word(24.0, 3.0, 0)
    assert_equal(p.len(), 1)
    assert_true(err_is(solve(p, one(100.0), Options()), Invalid.Space))
    p.set_space(4.0)
    p.push_gap(4.0, 1)
    p.push_word(16.0, 2.0, 0)
    p.set_end_hang(99, 4.0)
    p.set_start_hang(99, 4.0)

    assert_equal(Line().set_width(p), 0.0)
    var oob = Line(start=5, end=10, natural=12.0, word_spacing=3.0, tracking=2.0)
    assert_equal(oob.set_width(p), 12.0)
    assert_equal(p.natural(1, 1), 0.0)
    assert_equal(p.natural(2, 0), 0.0)
    assert_equal(p.natural(0, 99), p.natural(0, p.len()))
    assert_equal(p.get_opportunities(0, 99), p.get_opportunities(0, p.len()))
    assert_true(solve(p, one(100.0), Options()).is_ok())


def test_out_of_order_builder_calls_and_protrusion_mismatch_stay_safe() raises:
    var p = Paragraph(4.0)
    p.push_gap(4.0, 1)
    assert_true(p.is_empty())

    p.push_word(16.0, 2.0, 0)
    p.push_word(24.0, 3.0, 1)
    assert_equal(p.natural(0, 2), 40.0)
    assert_equal(p.get_opportunities(0, 2), 1.0)

    p.push_gap(2.0, 1)
    p.push_gap(3.0, 2)
    p.push_word(20.0, 2.0, 0)
    assert_equal(p.natural(1, 3), 49.0)
    assert_equal(p.get_opportunities(1, 3), 4.0)

    p.push_gap(4.0, 1)
    assert_true(solve(p, one(100.0), Options()).is_ok())

    var synced = Paragraph(4.0)
    synced.push_word(16.0, 2.0, 0)
    synced.set_protrusions([1.5], [2.5])
    synced.push_word(16.0, 2.0, 0)
    assert_true(solve(synced, one(100.0), Options()).is_ok())

    var mismatched = Paragraph(4.0)
    mismatched.push_word(16.0, 2.0, 0)
    mismatched.push_gap(4.0, 1)
    mismatched.push_word(16.0, 2.0, 0)
    mismatched.set_protrusions([1.0], [1.0, 1.0])
    assert_true(err_is(solve(mismatched, one(100.0), Options()), Invalid.Measure))
    mismatched.set_protrusions([1.0, 1.0], [1.0, 1.0, 1.0])
    assert_true(err_is(solve(mismatched, one(100.0), Options()), Invalid.Measure))


def nan_end_measure(s: String) -> Float64:
    return pnan() if s == "." else (4.0 if s == " " else 32.0)


def nan_start_measure(s: String) -> Float64:
    return pnan() if s == "“" else (4.0 if s == " " else 32.0)


def inf_end_measure(s: String) -> Float64:
    return pinf() if s == "." else (4.0 if s == " " else 32.0)


def kern_measure(s: String) -> Float64:
    return 4.0 if (s == " " or s == "“" or s == ".") else -2.0


def test_rejects_non_finite_paragraph_measurements_and_preserves_exact_lines_under_extreme_widths() raises:
    var opts = Options()
    var bads: List[Float64] = [pnan(), pinf(), -pinf()]
    for bi in range(3):
        var bad = bads[bi]
        var p = Paragraph(4.0)
        p.push_word(bad, 1.0, 0)
        assert_true(err_is(solve(p, one(100.0), opts), Invalid.Measure))

        var p2_ = Paragraph(4.0)
        p2_.push_word(16.0, 2.0, 0)
        p2_.push_gap(bad, 1)
        p2_.push_word(16.0, 2.0, 0)
        assert_true(err_is(solve(p2_, one(100.0), opts), Invalid.Measure))

    var overflow = Paragraph(4.0)
    overflow.push_word(fmax(), 1.0, 0)
    overflow.push_gap(4.0, 1)
    overflow.push_word(fmax(), 1.0, 0)
    assert_true(err_is(solve(overflow, one(100.0), opts), Invalid.Measure))

    var bads2: List[Float64] = [pnan(), pinf(), -1.0]
    for bi in range(3):
        var bad = bads2[bi]
        var p = Paragraph(4.0)
        p.push_word(16.0, bad, 0)
        assert_true(err_is(solve(p, one(100.0), opts), Invalid.Measure))

        var p2_ = Paragraph(4.0)
        p2_.push_word(16.0, 2.0, 0)
        p2_.set_end_hang(0, bad)
        assert_true(err_is(solve(p2_, one(100.0), opts), Invalid.Measure))

        var p3 = Paragraph(4.0)
        p3.push_word(16.0, 2.0, 0)
        p3.set_start_hang(0, bad)
        assert_true(err_is(solve(p3, one(100.0), opts), Invalid.Measure))

        var p4 = Paragraph(4.0)
        p4.push_word(16.0, 2.0, 0)
        p4.set_protrusions([bad], [0.0])
        assert_true(err_is(solve(p4, one(100.0), opts), Invalid.Measure))

        var p5 = Paragraph(4.0)
        p5.push_word(16.0, 2.0, 0)
        p5.set_protrusions([0.0], [bad])
        assert_true(err_is(solve(p5, one(100.0), opts), Invalid.Measure))

    var nan_end = Paragraph.from_text("word.", nan_end_measure)
    assert_true(err_is(solve(nan_end, one(100.0), opts), Invalid.Measure))
    var nan_start = Paragraph.from_text("“word", nan_start_measure)
    assert_true(err_is(solve(nan_start, one(100.0), opts), Invalid.Measure))
    var inf_end = Paragraph.from_text("word.", inf_end_measure)
    assert_true(err_is(solve(inf_end, one(100.0), opts), Invalid.Measure))

    var kern = Paragraph(4.0)
    kern.push_word(-2.0, 1.0, 0)
    kern.push_gap(-1.0, 1)
    kern.push_word(12.0, 2.0, 0)
    assert_true(solve(kern, one(100.0), opts).is_ok())

    var kern_punct = Paragraph.from_text("“word.", kern_measure)
    var kern_layout = solve(kern_punct, one(100.0), opts)
    assert_equal(kern_layout.layout.lines[0].opening, 0.0)
    assert_equal(kern_layout.layout.lines[0].hanging, 0.0)

    var huge = Paragraph(4.0)
    huge.push_word(1e160, 1.0, 0)
    huge.push_gap(4.0, 1)
    huge.push_word(1e160, 1.0, 0)
    var normal = Paragraph(4.0)
    normal.push_word(16.0, 2.0, 0)
    normal.push_gap(4.0, 1)
    normal.push_word(16.0, 2.0, 0)
    var modes = [Mode.Balanced, Mode.Strict]
    for mi in range(2):
        var exact = with_lines(with_mode(opts, modes[mi]), 2)
        var over = solve(huge, one(100.0), exact)
        assert_equal(len(over.layout.lines), 2)
        assert_equal(over.layout.lines[0].start, 0)
        assert_equal(over.layout.lines[0].end, 1)
        assert_equal(over.layout.lines[1].start, 1)
        assert_equal(over.layout.lines[1].end, 2)
        assert_true(isfinite(over.layout.cost))

        var under = solve(normal, one(1e160), exact)
        assert_equal(len(under.layout.lines), 2)
        assert_true(isfinite(under.layout.cost))

    var mixed = Paragraph(4.0)
    mixed.push_word(1e160, 1.0, 0)
    mixed.push_gap(4.0, 1)
    mixed.push_word(1e160, 1.0, 0)
    mixed.push_gap(4.0, 1)
    mixed.push_word(10.0, 1.0, 0)
    var mixed_exact = solve(mixed, one(100.0), with_lines(opts, 2))
    assert_equal(len(mixed_exact.layout.lines), 2)
    assert_equal(mixed_exact.layout.lines[0].end, 2)
    assert_true(isfinite(mixed_exact.layout.cost))

    var oadj = with_lines(opts, 2)
    oadj.adjacent_penalty = fmax()
    var max_adj = solve(normal, one(1e160), oadj)
    assert_equal(len(max_adj.layout.lines), 2)
    assert_true(isfinite(max_adj.layout.cost))

    var many = List[Float64]()
    for _ in range(65536):
        many.append(100.0)
    var two: List[Float64] = [100.0, 100.0]
    assert_true(solve(normal, many, opts) == solve(normal, two, opts))
    many[65535] = pnan()
    assert_true(err_is(solve(normal, many, opts), Invalid.Measure))


def base_options() -> Options:
    var b = Options()
    b.stretch = 0.0
    b.shrink = 0.0
    b.mode = Mode.Balanced
    b.tracking = 0.0
    b.compression_penalty = 0.0
    b.emergency_stretch = 0.0
    b.hanging = 0.0
    b.opening = 0.0
    b.protrusion = 0.0
    b.adjacent_penalty = 0.0
    b.last_line = 1.0
    b.ending = Ending.Soft
    b.widow_penalty = 0.0
    b.lines = None
    return b^


def test_zero_compression_and_widow_penalties_preserve_optimum_under_extreme_overflow() raises:
    var base = base_options()

    var single = Paragraph(1e-120)
    single.push_word(10.00390625, 1.0, 0)
    var single_layout = solve(single, one(10.0), base)
    assert_equal(single_layout.layout.cost, 1.0)
    assert_equal(single_layout.layout.lines[0].cost, 1.0)

    var three = Paragraph(1e-120)
    three.push_word(10.00390625, 1.0, 0)
    three.push_gap(0.0, 0)
    three.push_word(5.0, 1.0, 0)
    three.push_gap(0.0, 0)
    three.push_word(5.0, 1.0, 0)
    var unc = solve(three, one(10.0), base)
    assert_equal(len(unc.layout.lines), 2)
    assert_equal(unc.layout.lines[0].start, 0)
    assert_equal(unc.layout.lines[0].end, 1)
    assert_equal(unc.layout.lines[1].start, 1)
    assert_equal(unc.layout.lines[1].end, 3)
    assert_equal(unc.layout.lines[0].cost, 1.0)
    assert_equal(unc.layout.lines[1].cost, 1.0)
    assert_equal(unc.layout.cost, 2.0)

    var widow = Paragraph(1e-120)
    widow.push_word(10.00390625, 1.0, 0)
    widow.push_gap(0.0, 0)
    widow.push_word(2.0, 1.0, 0)
    widow.push_gap(0.0, 0)
    widow.push_word(-1e160, 1.0, 0)
    var endings = [Ending.Soft, Ending.Fit]
    for ei in range(2):
        var opts = with_lines(base, 2)
        opts.ending = endings[ei]
        var layout = solve(widow, one(10.0), opts)
        assert_equal(len(layout.layout.lines), 2)
        assert_equal(layout.layout.lines[0].start, 0)
        assert_equal(layout.layout.lines[0].end, 1)
        assert_equal(layout.layout.lines[1].start, 1)
        assert_equal(layout.layout.lines[1].end, 3)
        assert_equal(layout.layout.lines[0].cost, 1.0)
        assert_equal(layout.layout.lines[1].cost, 1.0)
        assert_equal(layout.layout.cost, 2.0)

    var positive = Paragraph(1.0)
    positive.push_word(1e120, 1.0, 0)
    positive.push_gap(1.0, 1)
    positive.push_word(10.0, 1.0, 0)
    positive.push_gap(1.0, 1)
    positive.push_word(10.0, 1.0, 0)
    var pos_layout = solve(positive, one(100.0), base)
    assert_true(pos_layout.layout.cost < 1e250)


def assert_all_finite(p: Paragraph, layout: Layout) raises:
    assert_true(isfinite(layout.cost))
    for i in range(len(layout.lines)):
        ref l = layout.lines[i]
        assert_true(isfinite(l.width))
        assert_true(isfinite(l.natural))
        assert_true(isfinite(l.word_spacing))
        assert_true(isfinite(l.tracking))
        assert_true(isfinite(l.hanging))
        assert_true(isfinite(l.opening))
        assert_true(isfinite(l.residual))
        assert_true(isfinite(l.cost))
        assert_true(isfinite(l.set_width(p)))


def build_five(space: Float64) -> Paragraph:
    var p = Paragraph(space)
    for i in range(5):
        if i > 0:
            p.push_gap(0.0, 2)
        p.push_word(10.0, 1.0, 2)
    return p^


def test_overflowing_flexibility_budgets_and_targets_keep_lines_finite() raises:
    var half_max = p2(1023)
    var modes = [Mode.Balanced, Mode.Strict]
    for mi in range(2):
        var mode = modes[mi]
        var exact_last = Paragraph(1e200)
        exact_last.push_word(10.0, 1e200, 0)
        exact_last.push_gap(4.0, 1)
        exact_last.push_word(10.0, 1e200, 0)
        var inf_opts = with_lines(Options(), 1)
        inf_opts.mode = mode
        inf_opts.stretch = 1e200
        inf_opts.tracking = 1e200
        var r = solve(exact_last, one(24.0), inf_opts)
        assert_all_finite(exact_last, r.layout)
        assert_equal(r.layout.lines[0].word_spacing, 0.0)
        assert_equal(r.layout.lines[0].tracking, 0.0)
        assert_equal(r.layout.lines[0].residual, 0.0)
        assert_equal(r.layout.lines[0].cost, 1.0)

        var exact_mid = Paragraph(1e200)
        exact_mid.push_word(10.0, 1e200, 2)
        exact_mid.push_gap(4.0, 1)
        exact_mid.push_word(10.0, 1.0, 0)
        r = solve(exact_mid, [10.0, 10.0], with_lines(inf_opts, 2))
        assert_all_finite(exact_mid, r.layout)
        assert_equal(r.layout.lines[0].word_spacing, 0.0)
        assert_equal(r.layout.lines[0].tracking, 0.0)
        assert_equal(r.layout.lines[0].residual, 0.0)
        assert_equal(r.layout.lines[0].cost, 1.0)

        var exact_ratio = Paragraph(half_max)
        exact_ratio.push_word(1.75 * half_max, 1.0, 2)
        var o = with_lines(Options(), 1)
        o.mode = mode
        o.shrink = 1.0
        o.tracking = 0.0
        o.compression_penalty = 2.0
        r = solve(exact_ratio, one(0.25 * half_max), o)
        assert_all_finite(exact_ratio, r.layout)
        assert_equal(r.layout.lines[0].word_spacing, -0.75 * half_max)
        assert_equal(r.layout.lines[0].residual, 0.0)
        assert_equal(r.layout.lines[0].fitness, 0)
        assert_equal(r.layout.lines[0].cost, 85.375)
        assert_equal(r.layout.lines[0].set_width(exact_ratio), 0.25 * half_max)

        var sp_stretch = Paragraph(1e200)
        sp_stretch.push_word(10.0, 2.0, 2)
        sp_stretch.push_gap(4.0, 1)
        sp_stretch.push_word(10.0, 1.0, 0)
        o = with_lines(Options(), 2)
        o.mode = mode
        o.stretch = 1e200
        o.tracking = 0.5
        r = solve(sp_stretch, [26.0, 20.0], o)
        assert_all_finite(sp_stretch, r.layout)
        assert_equal(r.layout.lines[0].word_spacing, 8.0)
        assert_equal(r.layout.lines[0].tracking, 0.0)
        assert_equal(r.layout.lines[0].residual, 0.0)

        var sp_shrink = Paragraph(1e308)
        sp_shrink.push_word(100.0, 1.0, 2)
        o = with_lines(Options(), 1)
        o.mode = mode
        o.shrink = 1.0
        o.tracking = 0.5
        r = solve(sp_shrink, one(50.0), o)
        assert_all_finite(sp_shrink, r.layout)
        assert_equal(r.layout.lines[0].word_spacing, -25.0)
        assert_equal(r.layout.lines[0].residual, 0.0)
        assert_true(r.layout.lines[0].tracking < 0.0 and abs(r.layout.lines[0].tracking) < 1e-306)

        for inner in range(2):
            var tr = Paragraph(4.0)
            tr.push_word(10.0, 1e200, inner)
            tr.push_gap(4.0, 1)
            tr.push_word(10.0, 1.0, 0)
            o = with_lines(Options(), 2)
            o.mode = mode
            o.stretch = 0.6
            o.tracking = 1e200
            r = solve(tr, [110.0, 100.0], o)
            assert_all_finite(tr, r.layout)
            assert_equal(r.layout.lines[0].word_spacing, 0.0)
            assert_equal(r.layout.lines[0].residual, 0.0)
            assert_true(r.layout.lines[0].tracking > 0.0)

        var both_shrink = Paragraph(1e308)
        both_shrink.push_word(100.0, 1e200, 0)
        both_shrink.push_gap(0.0, 2)
        both_shrink.push_word(100.0, 1e200, 0)
        o = with_lines(Options(), 1)
        o.mode = mode
        o.shrink = 1.0
        o.tracking = 1e200
        r = solve(both_shrink, one(100.0), o)
        assert_all_finite(both_shrink, r.layout)
        assert_equal(r.layout.lines[0].residual, 0.0)
        assert_true(r.layout.lines[0].word_spacing < 0.0 and abs(r.layout.lines[0].word_spacing) < 1e-89)
        assert_true(r.layout.lines[0].tracking < 0.0)

        r = solve(exact_mid, [40.0, 30.0], with_lines(inf_opts, 2))
        assert_all_finite(exact_mid, r.layout)
        close(r.layout.lines[0].word_spacing, 10.0, "2:1 scaled word_spacing")
        assert_equal(r.layout.lines[0].residual, 0.0)
        assert_true(r.layout.lines[0].tracking > 0.0)

        var sum_inf = Paragraph(1e308)
        sum_inf.push_word(20.0, 2.0, 1)
        sum_inf.push_gap(4.0, 1)
        sum_inf.push_word(10.0, 1.0, 0)
        o = with_lines(Options(), 2)
        o.mode = mode
        o.stretch = 1.0
        o.tracking = 5e307
        r = solve(sum_inf, [120.0, 40.0], o)
        assert_all_finite(sum_inf, r.layout)
        assert_equal(r.layout.lines[0].word_spacing, 50.0)
        assert_equal(r.layout.lines[0].tracking, 25.0)
        assert_equal(r.layout.lines[0].residual, 0.0)

        var zero_flex = Paragraph(1e308)
        zero_flex.push_word(20.0, 1.0, 2)
        zero_flex.push_gap(0.0, 0)
        zero_flex.push_word(10.0, 1.0, 0)
        o = with_lines(Options(), 2)
        o.mode = mode
        o.stretch = 0.0
        o.shrink = 0.0
        o.tracking = 0.0
        r = solve(zero_flex, [120.0, 40.0], o)
        assert_all_finite(zero_flex, r.layout)
        if mode == Mode.Balanced:
            assert_equal(r.layout.lines[0].word_spacing, 50.0)
            assert_equal(r.layout.lines[0].residual, 0.0)
        else:
            assert_equal(r.layout.lines[0].word_spacing, 0.0)
            assert_equal(r.layout.lines[0].residual, 100.0)

        var no_chars = Paragraph(1e200)
        no_chars.push_word(20.0, 0.0, 2)
        no_chars.push_gap(0.0, 0)
        no_chars.push_word(10.0, 0.0, 0)
        r = solve(no_chars, [60.0, 40.0], with_lines(inf_opts, 2))
        assert_all_finite(no_chars, r.layout)
        assert_equal(r.layout.lines[0].word_spacing, 20.0)
        assert_equal(r.layout.lines[0].tracking, 0.0)
        assert_equal(r.layout.lines[0].residual, 0.0)

        var target_inf = Paragraph(4.0)
        target_inf.push_word(-1e308, 1.0, 3)
        target_inf.set_start_hang(0, 1e308)
        target_inf.set_end_hang(0, 1e308)
        target_inf.push_gap(0.0, 0)
        target_inf.push_word(10.0, 1.0, 0)
        o = with_lines(Options(), 2)
        o.mode = mode
        o.hanging = 1.0
        o.opening = 1.0
        o.stretch = 0.0
        o.tracking = 0.0
        r = solve(target_inf, [1e308, 100.0], o)
        assert_all_finite(target_inf, r.layout)
        if mode == Mode.Balanced:
            var expected_ws = next_down(fmax() / 3.0)
            assert_equal(r.layout.lines[0].word_spacing, expected_ws)
            assert_equal(r.layout.lines[0].residual, fmax() - expected_ws * 3.0)
        else:
            assert_equal(r.layout.lines[0].word_spacing, 0.0)
            assert_equal(r.layout.lines[0].residual, fmax())

    var sum_cap = Paragraph(4.0)
    sum_cap.push_word(0.0, 1.0, 3)
    sum_cap.set_end_hang(0, 1e308)
    sum_cap.push_gap(0.0, 0)
    sum_cap.push_word(0.0, 1.0, 0)
    var o2 = with_lines(Options(), 2)
    o2.mode = Mode.Balanced
    o2.hanging = 1.0
    o2.stretch = 0.0
    o2.tracking = 0.5 * fmax()
    var r2 = solve(sum_cap, [1e308, 100.0], o2)
    assert_all_finite(sum_cap, r2.layout)

    var u = p2(971)
    var bisect_case = Paragraph(4.0)
    bisect_case.push_word(p2(1022) - u * 0.5, 1.0, 1)
    bisect_case.push_gap(0.0, 0)
    bisect_case.push_word(0.0, 1.0, 0)
    o2 = with_lines(Options(), 2)
    o2.mode = Mode.Balanced
    o2.stretch = 0.0
    o2.tracking = 1.5 * p2(1023) - u
    r2 = solve(bisect_case, [fmax(), 100.0], o2)
    assert_all_finite(bisect_case, r2.layout)
    assert_equal(r2.layout.lines[0].word_spacing, 0.75 * u)
    assert_equal(r2.layout.lines[0].residual, 0.25 * u)
    assert_equal(r2.layout.lines[0].set_width(bisect_case), fmax())

    var emerg = Paragraph(half_max)
    emerg.push_word(-0.5 * half_max, 1.0, 2)
    emerg.push_gap(0.0, 0)
    emerg.push_word(0.5 * half_max, 1.0, 0)
    o2 = with_lines(Options(), 2)
    o2.stretch = 1.0
    o2.tracking = 0.0
    o2.emergency_stretch = 1.0
    o2.adjacent_penalty = 0.0
    r2 = solve(emerg, [half_max, 0.25 * half_max], o2)
    assert_all_finite(emerg, r2.layout)
    assert_equal(r2.layout.lines[0].cost, 13.5)

    var end_fit = Paragraph(half_max)
    end_fit.push_word(half_max, 1.0, 0)
    end_fit.push_gap(0.0, 0)
    end_fit.push_word(0.0, 1.0, 2)
    o2 = with_lines(Options(), 2)
    o2.mode = Mode.Strict
    o2.stretch = 1.0
    o2.tracking = 0.0
    o2.last_line = 1.0
    o2.widow_penalty = 300.0
    o2.ending = Ending.Fit
    o2.adjacent_penalty = 0.0
    r2 = solve(end_fit, [half_max, half_max], o2)
    assert_all_finite(end_fit, r2.layout)
    assert_equal(r2.layout.lines[1].cost, 13.5)

    var mono = Options()
    mono.mode = Mode.Strict
    mono.stretch = 0.0
    mono.shrink = 0.0
    mono.tracking = 0.0
    mono.emergency_stretch = 0.0
    mono.adjacent_penalty = 0.0
    mono.widow_penalty = 0.0
    var small_p = build_five(4.0)
    var huge_p = build_five(1e308)
    assert_true(solve(small_p, one(20.0), mono) == solve(huge_p, one(20.0), mono))

    var tiny_gap = Paragraph(4.0)
    tiny_gap.push_word(0.0, 1.0, 0)
    tiny_gap.push_gap(0.0, 0)
    tiny_gap.push_word(10.0, 1.0, 0)
    tiny_gap.inner = [0.0, 1e-308, 1e-308]
    o2 = with_lines(Options(), 2)
    o2.mode = Mode.Balanced
    o2.stretch = 0.0
    o2.tracking = 0.0
    r2 = solve(tiny_gap, [1e200, 100.0], o2)
    assert_all_finite(tiny_gap, r2.layout)
    assert_equal(r2.layout.lines[0].word_spacing, fmax())


def test_signed_prefix_span_overflow_returns_invalid_measure() raises:
    var opts = Options()

    var wide_span = Paragraph(4.0)
    wide_span.push_word(-1e308, 1.0, 0)
    wide_span.push_word(1e308, 1.0, 0)
    wide_span.push_word(1e308, 1.0, 0)
    assert_true(err_is(solve(wide_span, one(100.0), opts), Invalid.Measure))

    var gap_span = Paragraph(4.0)
    gap_span.push_word(10.0, 1.0, 0)
    gap_span.push_gap(-1e308, 1)
    gap_span.push_word(10.0, 1.0, 0)
    gap_span.push_gap(1e308, 1)
    gap_span.push_word(10.0, 1.0, 0)
    gap_span.push_gap(1e308, 1)
    gap_span.push_word(10.0, 1.0, 0)
    assert_true(err_is(solve(gap_span, one(100.0), opts), Invalid.Measure))

    var combined = Paragraph(4.0)
    combined.push_word(1e308, 1.0, 0)
    combined.push_gap(1e308, 1)
    combined.push_word(0.0, 1.0, 0)
    assert_true(err_is(solve(combined, one(100.0), opts), Invalid.Measure))

    var g1 = p2(1023)
    var g0 = -p2(970)
    var tie = Paragraph(4.0)
    tie.push_word(0.0, 1.0, 0)
    tie.push_gap(g0, 1)
    tie.push_word(0.0, 1.0, 0)
    tie.push_gap(-g0, 0)
    tie.push_gap(g1, 0)
    tie.push_word(fmax() - g1, 1.0, 0)
    assert_true(err_is(solve(tie, one(100.0), opts), Invalid.Measure))

    var opp_overflow = Paragraph(4.0)
    opp_overflow.push_word(10.0, 1.0, 0)
    opp_overflow.push_gap(4.0, 1)
    opp_overflow.push_word(10.0, 1.0, 0)
    opp_overflow.opportunities = [0.0, 1e308]
    opp_overflow.inner = [0.0, 0.0, 1e308]
    assert_true(err_is(solve(opp_overflow, one(100.0), opts), Invalid.Measure))

    var char_overflow = Paragraph(4.0)
    char_overflow.push_word(10.0, 1.0, 0)
    char_overflow.characters = [-1e308, 1e308]
    assert_true(err_is(solve(char_overflow, one(100.0), opts), Invalid.Measure))

    assert_true(solve(Paragraph(4.0), one(100.0), opts).is_ok())
    var max_word = Paragraph(4.0)
    max_word.push_word(fmax(), 1.0, 0)
    assert_true(solve(max_word, one(100.0), opts).is_ok())
    var signed_ok = Paragraph(4.0)
    signed_ok.push_word(-1e308, 1.0, 0)
    signed_ok.push_word(1e308, 1.0, 0)
    assert_true(solve(signed_ok, one(100.0), opts).is_ok())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
