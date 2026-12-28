# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/fx_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.collections import Dict, Set
from rune_core.fx import FxHasher, fx_hash_u64, fx_hash_u32, fx_hash_u128, fx_hash_bytes


def test_fx_build_hasher_matches_reference_vectors() raises:
    # 64-bit reference values from the upstream test (the 32-bit branch is not ported).
    assert_equal(fx_hash_u64(0), UInt64(0))
    assert_equal(fx_hash_u64(1), UInt64(12157901119326311915))
    assert_equal(fx_hash_u32(100), UInt64(16751747135202103309))
    assert_equal(fx_hash_u128(UInt128(1)), UInt64(13032756267696824044))


def test_fx_hasher_handles_all_byte_slice_lengths_and_seeds() raises:
    var prev = fx_hash_bytes(List[UInt8]())
    for length in range(1, 65):
        var buf = List[UInt8]()
        for i in range(length):
            buf.append(UInt8((i * 31 + 7) % 256))
        var h = fx_hash_bytes(buf)
        assert_true(h != prev, "length collided with previous length")
        prev = h

    var a = FxHasher.with_seed(1)
    var b = FxHasher.with_seed(2)
    a.write_u64(42)
    b.write_u64(42)
    assert_true(a.finish() != b.finish())


def test_fx_map_and_set_round_trip() raises:
    # FxHashMap / FxHashSet are Dict / Set here (the stdlib supplies the hasher).
    var map = Dict[String, Int]()
    map["alpha"] = 1
    map["beta"] = 2
    assert_equal(map["alpha"], 1)
    assert_equal(map["beta"], 2)

    var set = Set[UInt32]()
    set.add(UInt32(7))
    assert_equal(len(set), 1)
    set.add(UInt32(7))
    assert_equal(len(set), 1)
    assert_true(UInt32(7) in set)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
