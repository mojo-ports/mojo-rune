from rune_text_types.tt_span_proof_stats import SpanProofCounters


def main():
    var counters = SpanProofCounters()
    counters.record_converted(2)
    counters.record_classified(3)
    counters.record_scanned(5)
    counters.record_allocated(7)
    var before = counters.reset()
    var after = counters.snapshot()
    print("before", before.converted, before.classified, before.scanned, before.allocated)
    print("after", after.converted, after.classified, after.scanned, after.allocated)
    counters.record_scanned(UInt64.max - 2)
    counters.record_scanned(5)
    print("saturated", counters.snapshot().scanned)
