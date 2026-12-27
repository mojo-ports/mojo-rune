# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_case_source import CaseBoundary, CaseRange, CaseSource, canonicalize_concealed, canonicalize_replacements


def test_concealed_edges_and_interior_boundaries() raises:
    var bounds: List[CaseBoundary] = [
        (UInt32(0), UInt32(0)), (UInt32(1), UInt32(0)), (UInt32(2), UInt32(1)),
        (UInt32(3), UInt32(1)), (UInt32(4), UInt32(2)), (UInt32(5), UInt32(2)),
    ]
    var source = CaseSource("[a]b!", bounds^, True)
    assert_true(source.has_concealed())
    assert_equal(source.shown_len(), UInt32(2))
    assert_equal(source.source(0, False), UInt32(0))
    assert_equal(source.source(1, False), UInt32(3))
    assert_equal(source.source(1, True), UInt32(2))
    assert_equal(source.source(2, True), UInt32(5))
    assert_equal(source.source_range(1, 1).value()[0], UInt32(2))
    assert_equal(source.source_range(1, 1).value()[1], UInt32(2))
    assert_equal(source.inner_source_range(0, 2).value()[0], UInt32(1))
    assert_equal(source.inner_source_range(0, 2).value()[1], UInt32(4))
    assert_false(Bool(source.inner_source_range(3, 2)))


def test_atomic_replacement_rounds_in_both_directions() raises:
    var bounds: List[CaseBoundary] = [(UInt32(0), UInt32(0)), (UInt32(2), UInt32(5))]
    var source = CaseSource("é", bounds^, False)
    assert_equal(source.shown(1, False), UInt32(0))
    assert_equal(source.shown(1, True), UInt32(5))
    assert_equal(source.source(2, False), UInt32(0))
    assert_equal(source.source(2, True), UInt32(2))
    assert_equal(source.source(UInt32.max, True), UInt32(2))


def test_canonical_ranges_floor_utf8_and_resolve_overlaps() raises:
    var ranges: List[CaseRange] = [
        (UInt(3), UInt(6)), (UInt(1), UInt(4)), (UInt(8), UInt(99)),
    ]
    var hidden = canonicalize_concealed("é🙂z", Span(ranges))
    assert_equal(len(hidden), 1)
    assert_equal(hidden[0][0], UInt32(0))
    assert_equal(hidden[0][1], UInt32(6))
    var raw: List[Tuple[CaseRange, String]] = [
        ((UInt(2), UInt(6)), "second"),
        ((UInt(1), UInt(3)), "first"),
        ((UInt(0), UInt(2)), "duplicate"),
        ((UInt(2), UInt(7)), "overlaps"),
        ((UInt(6), UInt.max), "last"),
    ]
    var reps = canonicalize_replacements("é🙂z", Span(raw))
    assert_equal(len(reps), 3)
    assert_equal(reps[0][2], "first")
    assert_equal(reps[1][2], "second")
    assert_equal(reps[2][2], "last")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
