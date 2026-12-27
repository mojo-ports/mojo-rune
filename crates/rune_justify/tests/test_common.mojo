# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-justify/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared helpers for the ported rune-justify tests."""
from std.math import isfinite, inf, nan
from std.memory import bitcast
from std.testing import assert_true, assert_equal
from rune_justify.lib import Paragraph, Options, Mode, Ending, LineCount, Layout, Line, Invalid, SolveResult


def pinf() -> Float64:
    return inf[DType.float64]()


def pnan() -> Float64:
    return nan[DType.float64]()


def p2(k: Int) -> Float64:
    """`2f64.powi(k)` for normal exponents."""
    return bitcast[DType.float64, 1](UInt64(k + 1023) << 52)


def fmax() -> Float64:
    return Float64.max_finite


def next_down(v: Float64) -> Float64:
    return bitcast[DType.float64, 1](UInt64(v.to_bits()) - 1)


def measure(text: String) -> Float64:
    """Justice's test measure: a space is 4 px, anything else 8 px."""
    var t = Float64(0.0)
    for c in text.codepoint_slices():
        t += 4.0 if c == " " else 8.0
    return t


def words(text: String) -> List[String]:
    var out = List[String]()
    for w in text.split():
        out.append(String(w))
    return out^


def join_words(w: List[String], start: Int, end: Int) -> String:
    var s = String()
    for i in range(start, end):
        if i > start:
            s += " "
        s += w[i]
    return s^


def line_text(w: List[String], l: Line) -> String:
    return join_words(w, l.start, l.end)


def all_text(w: List[String], layout: Layout) -> String:
    var s = String()
    for i in range(len(layout.lines)):
        if i > 0:
            s += " "
        s += line_text(w, layout.lines[i])
    return s^


struct Lcg(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> Float64:
        self.s = (self.s * 1664525 + 1013904223) & 0xFFFFFFFF
        return Float64(self.s) / 4294967296.0

    def below(mut self, n: Int) -> Int:
        return Int(self.next() * Float64(n))


def close(a: Float64, b: Float64, what: String) raises:
    assert_true(abs(a - b) < 5e-6 * max(abs(a), 1.0), what + ": values differ")


def err_is(r: SolveResult, e: Invalid) -> Bool:
    if not r.err:
        return False
    return r.err.value() == e


def with_lines(o: Options, k: Int) -> Options:
    var o2 = o.copy()
    o2.lines = LineCount.Exactly(k)
    return o2^


def with_ragged(o: Options) -> Options:
    var o2 = o.copy()
    o2.lines = LineCount.Ragged()
    return o2^


def with_mode(o: Options, m: Mode) -> Options:
    var o2 = o.copy()
    o2.mode = m
    return o2^


def one(w: Float64) -> List[Float64]:
    var l = List[Float64]()
    l.append(w)
    return l^


def lines_eq(a: List[Line], b: List[Line]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if not (a[i] == b[i]):
            return False
    return True
