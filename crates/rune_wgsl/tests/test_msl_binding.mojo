# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/msl/binding_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MSL binding tests (9 upstream tests). All deferred.

Blocked: compile_to_msl and MslBindTarget/MslOptions are not ported (msl/mod, msl/bindings
from 103.14 are still open). Re-enable with the 9 upstream test names once they land.
"""

from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
