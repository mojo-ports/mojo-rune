# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/config_tests.rs (2 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from std.sys.info import num_logical_cores
from rune_cli.config import default_jobs_from


def test_default_jobs_uses_available_parallelism_when_unset() raises:
    var expected = num_logical_cores()
    assert_equal(default_jobs_from(None, None), expected)
    assert_true(default_jobs_from(None, None) >= 1)


def test_default_jobs_prefers_valid_env_overrides() raises:
    assert_equal(default_jobs_from(String("6"), String("3")), 6)
    assert_equal(default_jobs_from(String(" 0 "), String("5")), 5)
    assert_equal(default_jobs_from(String("not-a-number"), String("8")), 8)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
