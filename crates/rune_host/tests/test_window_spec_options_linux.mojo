# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/spec/options/linux.rs
# Upstream has no unit tests for this file (its only examples are doc tests); these cover the builder.
from std.testing import assert_true, assert_false, TestSuite
from rune_host.window.spec.options.linux import LinuxWindowOptions


def test_default_keeps_taskbar_entry() raises:
    var o = LinuxWindowOptions()
    assert_false(o.skip_taskbar_hint)


def test_skip_taskbar_sets_and_clears() raises:
    var o = LinuxWindowOptions().skip_taskbar(True)
    assert_true(o.skip_taskbar_hint)
    var back = o.skip_taskbar(False)
    assert_false(back.skip_taskbar_hint)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
