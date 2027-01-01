# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/rare/native_view.rs (HostedNativeViewSlot)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the HostedNativeViewSlot trait. Upstream's native_view tests need threads and the rune-shell
implementation, so only the trait contract is checked here with a test-local slot."""
from std.testing import TestSuite, assert_true, assert_false

from rune_el.el.rare.native_view import HostedNativeViewSlot


struct FakeSlot(HostedNativeViewSlot, Copyable, ImplicitlyCopyable):
    var tab: Bool
    var hwnd: Bool
    var under: Bool

    def __init__(out self, tab: Bool, hwnd: Bool, under: Bool):
        self.tab = tab
        self.hwnd = hwnd
        self.under = under

    def takes_tab_focus(self) -> Bool:
        return self.tab

    def has_windows_hwnd_child(self) -> Bool:
        return self.hwnd

    def under_supported(self) -> Bool:
        return self.under


def check_slot[V: HostedNativeViewSlot](v: V) -> Bool:
    return v.takes_tab_focus() or v.under_runtime_gated()


def test_slot_methods() raises:
    var s = FakeSlot(True, False, True)
    assert_true(s.takes_tab_focus())
    assert_false(s.has_windows_hwnd_child())
    assert_true(s.under_supported())


def test_default_runtime_gated_is_false() raises:
    var s = FakeSlot(False, True, False)
    assert_false(s.under_runtime_gated())
    assert_false(check_slot(s))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
