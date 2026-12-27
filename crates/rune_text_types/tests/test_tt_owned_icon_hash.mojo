# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_types.tt_owned_icon_hash import owned_icon_content_hash

def test_content_hash_is_stable_and_sensitive_to_inputs() raises:
    var hash = owned_icon_content_hash("star", 24.0, "<path/>")
    assert_equal(hash, owned_icon_content_hash("star", 24.0, "<path/>"))
    assert_true(hash != owned_icon_content_hash("heart", 24.0, "<path/>"))
    assert_true(hash != owned_icon_content_hash("star", 24.0, "<circle/>"))
    assert_true(hash != owned_icon_content_hash("star", 25.0, "<path/>"))

def test_content_hash_canonicalizes_zero_and_nan() raises:
    assert_equal(owned_icon_content_hash("a", 0.0, "x"), owned_icon_content_hash("a", -0.0, "x"))
    var n1 = bitcast[DType.float32](UInt32(0x7FC00001))
    var n2 = bitcast[DType.float32](UInt32(0xFFC00002))
    assert_equal(owned_icon_content_hash("a", n1, "x"), owned_icon_content_hash("a", n2, "x"))

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
