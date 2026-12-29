# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/reentrancy_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# The one upstream test (auto_submit_and_reentrant_submit_preserve_fifo_order_without_deadlock)
# needs a rune_gpu Device and Queue and two threads or a submitting callback. Single-threaded
# port: marker only, no test here. Runs once rune_gpu and the reentrancy rules are ported.
from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
