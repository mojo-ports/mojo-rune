# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/tests/integration/bind_groups.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# MARKER (needs a rune_gpu device and FxRenderer bind groups; not run here):
#   a_steady_frame_reuses_its_bind_groups

from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
