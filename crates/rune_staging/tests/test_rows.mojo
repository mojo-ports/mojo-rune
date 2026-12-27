# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/buffer_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_staging.rows import padded_row_bytes, unpad_rows

def test_padded_row_bytes() raises:
    assert_equal(padded_row_bytes(0, 4), 0)
    assert_equal(padded_row_bytes(1, 4), 256)
    assert_equal(padded_row_bytes(64, 4), 256)
    assert_equal(padded_row_bytes(65, 4), 512)
    assert_equal(padded_row_bytes(2048, 1), 2048)
    assert_equal(padded_row_bytes(0xFFFFFFFF, 4), 0xFFFFFF00)

def test_unpad_rows() raises:
    var source: List[UInt8] = [1, 2, 3, 4, 0, 0, 0, 0, 5, 6, 7, 8]
    var rows = unpad_rows(source, 4, 3, 8)
    assert_equal(len(rows), 8)
    for i in range(8):
        assert_equal(rows[i], UInt8(i + 1))
    var repeated = unpad_rows(source, 4, 2, 0)
    assert_equal(len(repeated), 8)
    for i in range(8):
        assert_equal(repeated[i], UInt8(i % 4 + 1))

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
