# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_false, assert_true
from rune_text_types.tt_pretty_wrap_policy import PrettyWrapPolicy


def test_pretty_wrap_policy_transitions() raises:
    var policy = PrettyWrapPolicy.default()
    assert_false(policy.pretty_wrap())
    policy.set_pretty_wrap(True)
    assert_true(policy.pretty_wrap())
    policy.set_pretty_wrap(False)
    assert_false(policy.pretty_wrap())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
