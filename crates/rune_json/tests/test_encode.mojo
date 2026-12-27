# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_json.encode import write_escaped_str


def test_escaped_string() raises:
    var output = String()
    write_escaped_str(output, "hé\n\t\r\x01")
    assert_equal(output, '"hé\\n\\t\\r\\u0001"')


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
