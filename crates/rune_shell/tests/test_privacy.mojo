# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/privacy/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Privacy tests of privacy/mod.mojo and privacy/macos.mojo (step 121.19).

Ported (4 of 4 upstream tests, macOS expectations):
- `settings_uris_and_permission_conversion_match_platform_contracts`
  as `test_settings_uris_and_permission_conversion_match_platform_contracts`.
- `macos_status_mapping_and_usage_keys_and_helpers`
  as `test_macos_status_mapping_and_usage_keys_and_helpers`, without the `PrivacyError` Display
  checks: `PrivacyError` is not modelled in the port.
- `headless_overrides_request_and_settings_recording`
  as `test_headless_overrides_request_and_settings_recording`. The upstream global state is
  replaced by a fresh `HeadlessPrivacy` value, so no lock is needed.
- `usage_description_validation_rejects_missing_and_blank`
  as `test_usage_description_validation_rejects_missing_and_blank`.

Not ported: the live macOS and Windows paths (TCC, AVFoundation, `NSWorkspace` opens), which need a
macOS session and would prompt or launch System Settings. The Windows `open_settings_supported`
branch is not ported because the port targets macOS only.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_shell.privacy.mod import (
    PANE_ACCESSIBILITY,
    PANE_CAMERA,
    PANE_INPUT_MONITORING,
    PANE_MICROPHONE,
    PANE_SCREEN_RECORDING,
    PANE_STORAGE,
    PERM_ACCESSIBILITY,
    PERM_CAMERA,
    PERM_INPUT_MONITORING,
    PERM_MICROPHONE,
    PERM_SCREEN_RECORDING,
    STATUS_DENIED,
    STATUS_GRANTED,
    STATUS_NOT_DETERMINED,
    STATUS_RESTRICTED,
    STATUS_UNSUPPORTED,
    HeadlessPrivacy,
    macos_settings_uri,
    open_settings_supported,
    pane_from_permission,
    status_is_granted,
    status_is_supported,
    windows_settings_uri,
)
from rune_shell.privacy.macos import (
    is_valid_usage_description,
    map_av_authorization_status,
    usage_description_key,
)


def test_settings_uris_and_permission_conversion_match_platform_contracts() raises:
    assert_equal(pane_from_permission(PERM_ACCESSIBILITY), PANE_ACCESSIBILITY)
    assert_equal(pane_from_permission(PERM_SCREEN_RECORDING), PANE_SCREEN_RECORDING)
    assert_equal(pane_from_permission(PERM_INPUT_MONITORING), PANE_INPUT_MONITORING)
    assert_equal(pane_from_permission(PERM_MICROPHONE), PANE_MICROPHONE)
    assert_equal(pane_from_permission(PERM_CAMERA), PANE_CAMERA)

    assert_equal(
        macos_settings_uri(PANE_ACCESSIBILITY),
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
    )
    assert_equal(
        macos_settings_uri(PANE_SCREEN_RECORDING),
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
    )
    assert_equal(
        macos_settings_uri(PANE_INPUT_MONITORING),
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent",
    )
    assert_equal(
        macos_settings_uri(PANE_MICROPHONE),
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
    )
    assert_equal(
        macos_settings_uri(PANE_CAMERA),
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera",
    )
    assert_equal(
        macos_settings_uri(PANE_STORAGE),
        "x-apple.systempreferences:com.apple.settings.Storage",
    )

    assert_equal(windows_settings_uri(PANE_MICROPHONE), "ms-settings:privacy-microphone")
    assert_equal(windows_settings_uri(PANE_CAMERA), "ms-settings:privacy-webcam")
    assert_equal(windows_settings_uri(PANE_STORAGE), "ms-settings:storagesense")
    # Rust `None` is "" here.
    assert_equal(windows_settings_uri(PANE_ACCESSIBILITY), "")
    assert_equal(windows_settings_uri(PANE_SCREEN_RECORDING), "")
    assert_equal(windows_settings_uri(PANE_INPUT_MONITORING), "")

    for pane in range(6):
        assert_true(open_settings_supported(pane))


def test_macos_status_mapping_and_usage_keys_and_helpers() raises:
    assert_equal(map_av_authorization_status(0), STATUS_NOT_DETERMINED)
    assert_equal(map_av_authorization_status(1), STATUS_RESTRICTED)
    assert_equal(map_av_authorization_status(2), STATUS_DENIED)
    assert_equal(map_av_authorization_status(3), STATUS_GRANTED)
    assert_equal(map_av_authorization_status(99), STATUS_UNSUPPORTED)

    assert_equal(usage_description_key(PERM_MICROPHONE), "NSMicrophoneUsageDescription")
    assert_equal(usage_description_key(PERM_CAMERA), "NSCameraUsageDescription")
    assert_equal(usage_description_key(PERM_ACCESSIBILITY), "")
    assert_equal(usage_description_key(PERM_SCREEN_RECORDING), "")
    assert_equal(usage_description_key(PERM_INPUT_MONITORING), "")

    assert_true(status_is_granted(STATUS_GRANTED))
    assert_true(status_is_supported(STATUS_GRANTED))
    assert_false(status_is_granted(STATUS_DENIED))
    assert_true(status_is_supported(STATUS_DENIED))
    assert_false(status_is_granted(STATUS_UNSUPPORTED))
    assert_false(status_is_supported(STATUS_UNSUPPORTED))


def test_headless_overrides_request_and_settings_recording() raises:
    var h = HeadlessPrivacy()
    h.clear_state()

    assert_equal(h.status(PERM_SCREEN_RECORDING), STATUS_UNSUPPORTED)
    assert_equal(len(h.take_open_settings_requests()), 0)

    h.set_status(PERM_MICROPHONE, STATUS_NOT_DETERMINED)
    assert_equal(h.status(PERM_MICROPHONE), STATUS_NOT_DETERMINED)

    # No request result yet: the request reports the current status.
    assert_equal(h.request(PERM_MICROPHONE), STATUS_NOT_DETERMINED)

    h.set_request_result(PERM_MICROPHONE, STATUS_GRANTED)
    assert_equal(h.request(PERM_MICROPHONE), STATUS_GRANTED)
    assert_equal(h.status(PERM_MICROPHONE), STATUS_GRANTED)

    h.clear_status(PERM_MICROPHONE)
    assert_equal(h.status(PERM_MICROPHONE), STATUS_UNSUPPORTED)

    assert_true(h.open_system_settings(PANE_STORAGE))
    assert_true(h.open_privacy_settings(PERM_ACCESSIBILITY))
    var opened = h.take_open_settings_requests()
    assert_equal(len(opened), 2)
    assert_equal(opened[0], PANE_STORAGE)
    assert_equal(opened[1], PANE_ACCESSIBILITY)
    assert_equal(len(h.take_open_settings_requests()), 0)

    h.clear_state()


def test_usage_description_validation_rejects_missing_and_blank() raises:
    # Non-`NSString` `Info.plist` entries are rejected before reaching this check (in the live path).
    assert_false(is_valid_usage_description(False, ""))
    assert_false(is_valid_usage_description(True, ""))
    assert_false(is_valid_usage_description(True, "   \n\t"))
    assert_false(is_valid_usage_description(True, "\u00A0\u2003"))
    assert_true(is_valid_usage_description(True, "Needed for voice"))
    assert_true(is_valid_usage_description(True, "  Needed for voice  "))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
