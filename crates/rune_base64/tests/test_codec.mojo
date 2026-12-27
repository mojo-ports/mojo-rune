# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-base64/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_base64.codec import STANDARD, STANDARD_NO_PAD, URL_SAFE_NO_PAD


def test_vectors() raises:
    assert_equal(STANDARD.encode("".as_bytes()), "")
    assert_equal(STANDARD.encode("f".as_bytes()), "Zg==")
    assert_equal(STANDARD.encode("fo".as_bytes()), "Zm8=")
    assert_equal(STANDARD.encode("foo".as_bytes()), "Zm9v")
    assert_equal(STANDARD_NO_PAD.encode("fo".as_bytes()), "Zm8")
    var bytes = URL_SAFE_NO_PAD.decode("-_8".as_bytes())
    assert_equal(len(bytes), 2)
    assert_equal(bytes[0], 251)
    assert_equal(bytes[1], 255)


def test_rejects_invalid_input() raises:
    var cases: List[String] = ["Zh==", "Zg", "Zg=a", "Zg=!", "A==="]
    for i in range(len(cases)):
        var rejected = False
        try:
            _ = STANDARD.decode(cases[i].as_bytes())
        except:
            rejected = True
        assert_true(rejected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
