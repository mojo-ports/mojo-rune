from std.testing import TestSuite, assert_equal
from rune_text_types.tt_span_proof_stats import SpanProofCounters, SpanProofStats


def test_records_snapshot_and_reset() raises:
    var counters = SpanProofCounters()
    counters.record_converted(2)
    counters.record_classified(3)
    counters.record_scanned(5)
    counters.record_allocated(7)
    var current = counters.snapshot()
    assert_equal(current.converted, UInt64(2))
    assert_equal(current.classified, UInt64(3))
    assert_equal(current.scanned, UInt64(5))
    assert_equal(current.allocated, UInt64(7))
    var previous = counters.reset()
    assert_equal(previous.converted, UInt64(2))
    assert_equal(previous.classified, UInt64(3))
    assert_equal(previous.scanned, UInt64(5))
    assert_equal(previous.allocated, UInt64(7))
    current = counters.snapshot()
    assert_equal(current.converted, UInt64(0))
    assert_equal(current.classified, UInt64(0))
    assert_equal(current.scanned, UInt64(0))
    assert_equal(current.allocated, UInt64(0))


def test_updates_saturate_at_u64_max() raises:
    var counters = SpanProofCounters()
    counters.record_scanned(UInt64.max - 3)
    counters.record_scanned(8)
    assert_equal(counters.snapshot().scanned, UInt64.max)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
