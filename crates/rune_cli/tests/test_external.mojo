# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/tests/external.rs (2 tests): DEFERRED.
# Both tests spawn the `rune` binary (CARGO_BIN_EXE_rune) to run external `rune-<name>` plugins; they need run()
# (lib/main, part 144.2) and external.rs (part 144.12) with process spawning. No test runs yet.
from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
