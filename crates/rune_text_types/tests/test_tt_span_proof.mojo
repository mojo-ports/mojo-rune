# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/proof.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_span import Span as TextSpan
from rune_text_types.tt_span_proof import CertifiedSpans, SpanProof, resolve_layout_spans


def test_certification_and_invalidation() raises:
    var spans = CertifiedSpans.with_capacity(8)
    assert_true(spans.is_paint_only_and_disjoint())
    spans.push(TextSpan(0, 2))
    spans.push(TextSpan(2, 3))
    assert_true(spans.is_paint_only_and_disjoint())
    spans.push(TextSpan(1, 4).bold())
    assert_true(spans.proof() == SpanProof.UNCERTIFIED)
    spans.truncate(2)
    assert_true(spans.proof() == SpanProof.UNCERTIFIED)
    assert_true(spans.recertify() == SpanProof.EMPTY)
    var editable = spans.as_mut_slice()
    editable[1].start = 1
    assert_true(spans.proof() == SpanProof.UNCERTIFIED)
    assert_true(spans.recertify().is_paint_only())
    assert_false(spans.is_sorted_disjoint())
    spans.clear()
    assert_true(spans.is_paint_only_and_disjoint())


def test_layout_subset_has_its_own_disjointness() raises:
    var spans = CertifiedSpans()
    spans.push(TextSpan(0, 3).bold())
    spans.push(TextSpan(2, 6))
    spans.push(TextSpan(3, 5).with_italic())
    spans.push(TextSpan(5, 5).bold())
    var resolved = resolve_layout_spans(spans.as_slice(), spans.proof())
    assert_equal(len(resolved[0]), 2)
    assert_true(resolved[1])
    assert_false(resolved[2])


def test_splice_preserves_capacity_and_rebases_survivors() raises:
    var spans = CertifiedSpans.with_capacity(16)
    spans.push(TextSpan(1, 2))
    spans.push(TextSpan(3, 4).bold())
    spans.push(TextSpan(7, 10))
    var replacement = [TextSpan(0, 1), TextSpan(1, 2)]
    var capacity = spans.capacity()
    spans.splice_in_place(0, 1, Span(replacement), -5)
    assert_equal(spans.capacity(), capacity)
    assert_equal(len(spans), 3)
    assert_equal(spans.as_slice()[2].start, UInt32(2))
    assert_equal(spans.as_slice()[2].end, UInt32(5))
    assert_true(spans.is_paint_only_and_disjoint())
    spans.replace_byte_range(1, 2, 4)
    assert_true(spans.proof() == SpanProof.UNCERTIFIED)
    assert_equal(spans.as_slice()[1].start, UInt32(5))
    assert_equal(spans.as_slice()[1].end, UInt32(8))


def _shift(mut delta: UInt32, start: UInt32, end: UInt32) -> Tuple[UInt32, UInt32]:
    return (start + delta, end + delta)


def test_remap_and_merge_invalidate_verified_ranges() raises:
    var spans = CertifiedSpans.from_spans([TextSpan(2, 7)])
    var added = [TextSpan(3, 4).bold()]
    spans.merge(Span(added))
    assert_true(spans.proof() == SpanProof.UNCERTIFIED)
    assert_equal(len(spans), 3)
    var delta = UInt32(10)
    spans.remap_ranges(delta, _shift)
    assert_equal(spans.as_slice()[0].start, UInt32(12))
    assert_true(spans.recertify().is_sorted_disjoint())
    assert_false(spans.is_paint_only())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
