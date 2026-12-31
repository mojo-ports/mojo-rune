# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/message_dialog/macos.rs
# and crates/rune-shell/src/open_url.rs (macOS `open`), copyright (c) 2026 Anomaly, MIT License.
"""Tests for the macOS backends of message_dialog and open_url (step 121.2).

Only pure mapping helpers and the rejection path of `open_macos` run here. No dialog is shown and
no link is opened, so the tests need no window server.
"""

from std.sys import CompilationTarget
from std.testing import TestSuite, assert_equal, assert_true

from rune_shell.message_dialog.mod import (
    alert_style_raw,
    button_key_equivalent,
    map_modal_response,
    message_result_clicked,
    MessageKind,
)
from rune_shell.login_item.mod import (
    LoginItemMemory,
    LoginItemOptions,
    enable_with,
    status_name,
    status_with,
)
from rune_shell.open_url.mod import open_macos


def _clicked(index_or_none: Optional[Int]) -> Int:
    if index_or_none:
        return index_or_none.value()
    return -1


def test_modal_response_maps_buttons_in_order() raises:
    assert_equal(_clicked(message_result_clicked(map_modal_response(1000, 2))), 0)
    assert_equal(_clicked(message_result_clicked(map_modal_response(1001, 2))), 1)


def test_modal_response_out_of_range_is_dismissed() raises:
    assert_equal(_clicked(message_result_clicked(map_modal_response(1002, 2))), -1)
    # NSModalResponseStop (-1000) and other negative codes are dismissals too.
    assert_equal(_clicked(message_result_clicked(map_modal_response(-1000, 2))), -1)


def test_alert_style_raw_values() raises:
    assert_equal(alert_style_raw(MessageKind.Warning), 0)
    assert_equal(alert_style_raw(MessageKind.Info), 1)
    assert_equal(alert_style_raw(MessageKind.Error), 2)


def test_key_equivalent_for_default_and_cancel() raises:
    var key = button_key_equivalent(0, Optional[Int](0), Optional[Int](1))
    assert_true(Bool(key))
    assert_equal(key.value(), "\r")
    var cancel = button_key_equivalent(1, Optional[Int](0), Optional[Int](1))
    assert_true(Bool(cancel))
    assert_true(cancel.value().byte_length() == 1)
    # Button 0 is not the default here, so AppKit's Return on it must be cleared.
    var cleared = button_key_equivalent(0, Optional[Int](2), None)
    assert_true(Bool(cleared))
    assert_equal(cleared.value(), "")
    assert_true(not Bool(button_key_equivalent(2, Optional[Int](0), Optional[Int](1))))


def test_open_macos_rejects_unparseable_link() raises:
    comptime if CompilationTarget.is_macos():
        # A space makes NSURL.URLWithString: return nil, so nothing is opened.
        var raised = False
        try:
            open_macos("http://exa mple.com/")
        except:
            raised = True
        assert_true(raised)


def test_login_item_unbundled_is_not_registered() raises:
    comptime if CompilationTarget.is_macos():
        # `mojo run` is not a .app bundle, so the live query reports NotFound and enable refuses
        # before any SMAppService registration is attempted (nothing is changed on the machine).
        var memory = LoginItemMemory()
        var status = status_with(LoginItemOptions(), False, memory, None)
        assert_true(status_name(status) == "NotFound")
        var raised = False
        try:
            _ = enable_with(LoginItemOptions(), False, memory, None)
        except:
            raised = True
        assert_true(raised)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
