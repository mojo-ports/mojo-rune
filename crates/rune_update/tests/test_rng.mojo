# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/tests/rng.rs
# (test: shrink_trace_produces_one_minimal_witness). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported: the 1-minimal delta debugging helper shrink_trace, specialized from generic T to Int,
# and its single upstream test. The predicate is a pred code, since Mojo 1.3 function-typed arguments
# and closures are not usable here.
# Not ported (no upstream test, and not needed by the test): SplitMix64, fuzz_seed and fuzz_iters
# (environment reads), TempDir (filesystem RAII helper).
# Not ported, 0 upstream tests:
#   - src/tests/loopback_server.rs: spawns threads and binds sockets (thread and network rule).
#   - src/tests/mod.rs: module declarations only.
from std.testing import TestSuite, assert_equal


def contains_value(seq: List[Int], value: Int) -> Bool:
    for i in range(len(seq)):
        if seq[i] == value:
            return True
    return False


comptime PRED_SEVEN_AND_FORTY_TWO = 1


def fails_for(pred: Int, seq: List[Int]) -> Bool:
    # Mojo 1.3 has no closures and rejects function-typed arguments here, so the
    # upstream predicate is selected by code.
    if pred == PRED_SEVEN_AND_FORTY_TWO:
        return contains_value(seq, 7) and contains_value(seq, 42)
    return False


def slice_range(src: List[Int], start: Int, end: Int) -> List[Int]:
    var out = List[Int]()
    for i in range(start, end):
        out.append(src[i])
    return out^


def remove_range(src: List[Int], start: Int, end: Int) -> List[Int]:
    var out = List[Int]()
    for i in range(0, start):
        out.append(src[i])
    for i in range(end, len(src)):
        out.append(src[i])
    return out^


def remove_index(src: List[Int], index: Int) -> List[Int]:
    return remove_range(src, index, index + 1)


def shrink_trace(trace: List[Int], pred: Int) -> List[Int]:
    var cur = trace.copy()
    if len(cur) <= 1 or not fails_for(pred, cur):
        return cur^

    var n = 2
    while len(cur) >= 2:
        var chunks = n
        var chunk_size = (len(cur) + chunks - 1) // chunks
        var reduced = False

        # First try keeping only one chunk.
        for i in range(chunks):
            var start = i * chunk_size
            if start >= len(cur):
                break
            var end = min(start + chunk_size, len(cur))
            var cand = slice_range(cur, start, end)
            if len(cand) > 0 and len(cand) < len(cur) and fails_for(pred, cand):
                cur = cand^
                n = 2
                reduced = True
                break
        if reduced:
            continue

        # Next try removing one chunk (complement).
        for i in range(chunks):
            var start = i * chunk_size
            if start >= len(cur):
                break
            var end = min(start + chunk_size, len(cur))
            var cand = remove_range(cur, start, end)
            if len(cand) > 0 and fails_for(pred, cand):
                cur = cand^
                n = max(n - 1, 2)
                reduced = True
                break
        if reduced:
            continue

        if n >= len(cur):
            break
        n = min(n * 2, len(cur))

    # Final 1-element fixed-point pass guaranteeing strict 1-minimality.
    while True:
        var removed = False
        for i in range(len(cur)):
            if len(cur) <= 1:
                break
            var cand = remove_index(cur, i)
            if fails_for(pred, cand):
                cur = cand^
                removed = True
                break
        if not removed:
            break

    return cur^


def test_shrink_trace_produces_one_minimal_witness() raises:
    var trace = List[Int]()
    for i in range(64):
        trace.append(i)
    var witness = shrink_trace(trace, PRED_SEVEN_AND_FORTY_TWO)
    assert_equal(len(witness), 2)
    assert_equal(witness[0], 7)
    assert_equal(witness[1], 42)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
