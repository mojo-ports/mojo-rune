# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mac/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`rune-mac` tests (both upstream tests) plus headless checks of the AppKit helpers and `launch`.

Deviation: `busy` reads `HOME`, so the test sets `HOME` with `setenv` (upstream `set_var`).
"""

from std.ffi import external_call
from std.os import getenv, rmdir
from std.os.path import exists
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_objc.cf.sys import kCFRunLoopDefaultMode
from rune_objc.cf.values import CFRunLoop
from rune_objc.mac.quiet import launch
from rune_objc.runtime.dispatch import send
from rune_objc.runtime.mod import cstr
from rune_objc.sel import require_class
from rune_objc.mac.lib import busy, is_full_screen, key_window, parse_size, remember_frame, saved_size


def test_parses_appkits_frame_string() raises:
    var s = parse_size("1645 0 716 1084 0 0 1728 1084 ")
    assert_true(Bool(s))
    assert_equal(s.value()[0], 716.0)
    assert_equal(s.value()[1], 1084.0)
    assert_false(Bool(parse_size("12 30")))
    assert_false(Bool(parse_size("")))


def _setenv(name: String, value: String):
    var n = cstr(name)
    var v = cstr(value)
    _ = external_call["setenv", Int32](n.unsafe_ptr(), v.unsafe_ptr(), Int32(1))


def test_busy_holds_a_marker_named_for_this_process() raises:
    var pid = String(external_call["getpid", Int32]())
    var old_home = getenv("HOME")
    var home = "/tmp/rune-mac-busy-" + pid
    _setenv("HOME", home)
    var marker = home + "/Library/Caches/mac-app/busy/" + pid
    busy(True)
    assert_true(exists(marker))
    busy(False)
    assert_false(exists(marker))
    for d in ["/Library/Caches/mac-app/busy", "/Library/Caches/mac-app", "/Library/Caches", "/Library", ""]:
        rmdir(home + d)
    _setenv("HOME", old_home)


def test_headless_appkit_helpers() raises:
    # No window exists in a test binary: every helper takes its "no window" branch.
    assert_false(remember_frame("rune-mac-test"))
    assert_equal(key_window(), 0)
    assert_false(is_full_screen())
    assert_false(Bool(saved_size("rune-mac-test-never-saved")))


def test_quiet_launch_prohibits_then_restores_activation() raises:
    # Without `MAC_APP_QUIET`, `launch` does nothing.
    var app = send[Int](require_class("NSApplication"), "sharedApplication")
    launch()
    var before = send[Int](app, "activationPolicy")
    _setenv("MAC_APP_QUIET", "1")
    launch()
    assert_equal(getenv("MAC_APP_QUIET"), "")
    assert_equal(send[Int](app, "activationPolicy"), 2)
    # `check` runs on the main queue every 250 ms; a test binary is never hidden, so after
    # 20 tries (5 s) it turns the app regular again.
    _ = CFRunLoop.run_in_mode(kCFRunLoopDefaultMode(), 6.0, False)
    assert_equal(send[Int](app, "activationPolicy"), 0)
    _ = before


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
