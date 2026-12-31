# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/settings_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Port status: 9 of 12 upstream tests ported in part or full.
# - macos_settings_url_handles_bundle_id_absent_empty_and_special_chars: ported.
# - macos_settings_candidates_and_fallback_dispatch: ported. The candidate list and the
#   fallback dispatch (dispatch_macos_open_settings, via the SettingsUrlOpener trait) are ported.
# - windows_settings_uri_and_shell_execute_result_mapping: ported (the Rust Result is reduced
#   to the bool from windows_shell_execute_ok).
# - ios_settings_url_selection_prefers_notification_settings_then_app_settings: ported.
# - open_settings_error_display_and_unsupported_helper: partly ported. The message text and
#   the unsupported flag are checked. unsupported_for_platform is not ported.
# - headless_open_settings_records_and_drains_requests: ported for the headless branch
#   (open_settings_headless). The live open_settings_system path is platform FFI, not ported.
# - android_settings_intents_flags_and_fallback_dispatch: partly ported. Intents, actions and
#   flags are checked. dispatch_android_open_settings needs a closure, so it is left out.
# - open_settings_supported_matches_target_platform: ported (macOS target only).
# - unsupported_platform_live_open_settings_returns_unsupported: not ported (non-macOS target).
# - android_uninitialized_live_open_settings_returns_failed: not ported (Android target).
# - thread_local_headless_override_toggles_cleanly: ported through NotifySettingsState.
# - rune_core_headless_signal_automatically_engages_recording: ported. The scoped-guard part
#   uses rune_core's HeadlessState instead of the thread-local statics.
from std.testing import assert_true, assert_equal, TestSuite
from rune_notify.settings import *
from rune_core.headless import HeadlessState


def bytes_string(vals: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(vals))


def test_macos_settings_url_handles_bundle_id_absent_empty_and_special_chars() raises:
    assert_equal(macos_settings_url(None), MACOS_SETTINGS_URL)
    assert_equal(macos_settings_url(Optional[String]("")), MACOS_SETTINGS_URL)
    assert_equal(macos_settings_url(Optional[String]("   \t ")), MACOS_SETTINGS_URL)
    var nul = List[UInt8]()
    for b in "com.example".as_bytes():
        nul.append(b)
    nul.append(0)
    for b in "bad".as_bytes():
        nul.append(b)
    assert_equal(
        macos_settings_url(Optional[String](bytes_string(nul))), MACOS_SETTINGS_URL
    )
    assert_equal(
        macos_settings_url(Optional[String]("com.example\nbad")), MACOS_SETTINGS_URL
    )
    assert_equal(
        macos_settings_url(Optional[String]("com.example\rbad")), MACOS_SETTINGS_URL
    )

    assert_equal(
        macos_settings_url(Optional[String]("com.example.MyApp")),
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.example.MyApp",
    )
    assert_equal(
        macos_settings_url(Optional[String]("  ai.opencode.rune-app_1~beta  ")),
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=ai.opencode.rune-app_1~beta",
    )
    assert_equal(
        macos_settings_url(Optional[String]("com.example.My App&x=1#frag?q=%20")),
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.example.My%20App%26x%3D1%23frag%3Fq%3D%2520",
    )
    assert_equal(
        macos_settings_url(Optional[String]("com.example.café")),
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.example.caf%C3%A9",
    )
    assert_equal(percent_encode_query_value("a+b/c:d"), "a%2Bb%2Fc%3Ad")


struct RecordingOpener(SettingsUrlOpener):
    """Records every URL tried; fails the specific URL, or all URLs, as configured."""

    var tried: List[String]
    var mode: Int  # 0: all succeed, 1: specific fails, 2: all fail, 3: all unsupported

    def __init__(out self, mode: Int):
        self.tried = List[String]()
        self.mode = mode

    def open_url(mut self, url: String) -> Optional[OpenSettingsError]:
        self.tried.append(url)
        if self.mode == 0:
            return None
        if self.mode == 1 and "?id=" not in url:
            return None
        if self.mode == 3:
            return OpenSettingsError(True, "older macOS")
        return OpenSettingsError(False, "refused " + url)


def test_macos_settings_dispatch_fallback_and_unsupported() raises:
    var specific = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.example.app"

    var ok = RecordingOpener(0)
    assert_true(not dispatch_macos_open_settings(Optional[String]("com.example.app"), ok))
    assert_equal(len(ok.tried), 1)
    assert_equal(ok.tried[0], specific)

    var fallback = RecordingOpener(1)
    assert_true(not dispatch_macos_open_settings(Optional[String]("com.example.app"), fallback))
    assert_equal(len(fallback.tried), 2)
    assert_equal(fallback.tried[1], MACOS_SETTINGS_URL)

    var refused = RecordingOpener(2)
    var err = dispatch_macos_open_settings(Optional[String]("com.example.app"), refused)
    assert_true(err.__bool__())
    assert_true(MACOS_SETTINGS_URL in err.value().message())
    assert_equal(len(refused.tried), 2)

    var unsupported = RecordingOpener(3)
    var unsup = dispatch_macos_open_settings(Optional[String]("com.example.app"), unsupported)
    assert_true(unsup.__bool__())
    assert_true(unsup.value().is_unsupported())
    assert_equal(len(unsupported.tried), 1)


def test_macos_settings_candidates_order() raises:
    var specific = macos_settings_candidates(Optional[String]("com.example.app"))
    assert_equal(len(specific), 2)
    assert_equal(
        specific[0],
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.example.app",
    )
    assert_equal(specific[1], MACOS_SETTINGS_URL)
    var pane_only = macos_settings_candidates(None)
    assert_equal(len(pane_only), 1)
    assert_equal(pane_only[0], MACOS_SETTINGS_URL)


def test_windows_settings_uri_and_shell_execute_result_mapping() raises:
    assert_equal(WINDOWS_SETTINGS_URI, "ms-settings:notifications")
    assert_true(windows_shell_execute_ok(33))
    assert_true(windows_shell_execute_ok(42))
    assert_true(not windows_shell_execute_ok(32))
    assert_true(not windows_shell_execute_ok(0))
    assert_true(not windows_shell_execute_ok(2))


def test_ios_settings_url_selection_prefers_notification_settings_then_app_settings() raises:
    var a = select_ios_settings_url(
        Optional[String]("app-settings:notif"), Optional[String]("app-settings:")
    )
    assert_equal(a.value(), "app-settings:notif")
    var b = select_ios_settings_url(None, Optional[String]("app-settings:"))
    assert_equal(b.value(), "app-settings:")
    var c = select_ios_settings_url(Optional[String](""), Optional[String]("app-settings:"))
    assert_equal(c.value(), "app-settings:")
    assert_true(not select_ios_settings_url(None, None))
    assert_true(
        not select_ios_settings_url(Optional[String](""), Optional[String](""))
    )


def test_open_settings_error_display_and_unsupported_flag() raises:
    var unsupported = OpenSettingsError(True, "unsupported platform")
    assert_true(unsupported.is_unsupported())
    assert_true("unsupported" in unsupported.message())

    var failed = OpenSettingsError(False, "no handler")
    assert_true(not failed.is_unsupported())
    assert_true("no handler" in failed.message())
    assert_equal(MEMORY_ENV, "RUNE_NOTIFY")


def test_android_settings_intents_flags_and_actions() raises:
    assert_equal(
        ANDROID_ACTION_APP_NOTIFICATION_SETTINGS,
        "android.settings.APP_NOTIFICATION_SETTINGS",
    )
    assert_equal(ANDROID_EXTRA_APP_PACKAGE, "android.provider.extra.APP_PACKAGE")
    assert_equal(
        ANDROID_ACTION_APPLICATION_DETAILS_SETTINGS,
        "android.settings.APPLICATION_DETAILS_SETTINGS",
    )
    assert_equal(
        android_settings_intent_action(ANDROID_INTENT_APP_NOTIFICATION_SETTINGS),
        ANDROID_ACTION_APP_NOTIFICATION_SETTINGS,
    )
    assert_equal(
        android_settings_intent_action(ANDROID_INTENT_APPLICATION_DETAILS_SETTINGS),
        ANDROID_ACTION_APPLICATION_DETAILS_SETTINGS,
    )

    assert_equal(android_settings_intent_flags(True), 0)
    assert_equal(android_settings_intent_flags(False), INTENT_FLAG_ACTIVITY_NEW_TASK)

    for api in [0, 21, 25]:
        var only = android_settings_intents(api)
        assert_equal(len(only), 1)
        assert_equal(only[0], ANDROID_INTENT_APPLICATION_DETAILS_SETTINGS)
    for api in [26, 33, 35]:
        var both = android_settings_intents(api)
        assert_equal(len(both), 2)
        assert_equal(both[0], ANDROID_INTENT_APP_NOTIFICATION_SETTINGS)
        assert_equal(both[1], ANDROID_INTENT_APPLICATION_DETAILS_SETTINGS)


def test_open_settings_supported_matches_macos_target() raises:
    assert_true(open_settings_supported())


def test_headless_state_records_and_drains_requests() raises:
    var core = HeadlessState()
    var st = NotifySettingsState()
    assert_true(not st.is_headless(core))
    st.set_headless(True)
    assert_true(st.is_headless(core))
    st.record_open_settings_request()
    st.record_open_settings_request()
    assert_equal(st.take_open_settings_requests(), 2)
    assert_equal(st.take_open_settings_requests(), 0)


def test_headless_open_settings_records_and_drains_requests() raises:
    var core = HeadlessState()
    var st = NotifySettingsState()
    st.set_headless(True)
    assert_true(st.open_settings_headless(core))
    assert_true(st.open_settings_headless(core))
    assert_equal(st.take_open_settings_requests(), 2)
    assert_equal(st.take_open_settings_requests(), 0)
    st.set_headless(False)
    assert_true(not st.open_settings_headless(core))
    assert_equal(st.take_open_settings_requests(), 0)


def test_thread_override_toggles_cleanly() raises:
    var core = HeadlessState()
    var st = NotifySettingsState()
    var prev = st.swap_headless_for_thread(Optional[Bool](False))
    assert_true(not prev)
    assert_true(not st.is_headless(core))
    var mid = st.swap_headless_for_thread(Optional[Bool](True))
    assert_equal(mid.value(), False)
    assert_true(st.is_headless(core))
    _ = st.swap_headless_for_thread(prev)


def test_is_headless_sources_and_core_signal() raises:
    assert_true(not is_headless_with(None, False, False, False, False, False))
    assert_true(is_headless_with(None, False, False, True, False, False))
    assert_true(is_headless_with(None, False, False, False, True, False))
    assert_true(is_headless_with(None, False, False, False, False, True))

    var core = HeadlessState()
    assert_true(not is_headless_with(None, False, False, core.is_headless(), False, False))
    core.set_headless_for_thread(Optional[Bool](True))
    assert_true(is_headless_with(None, False, False, core.is_headless(), False, False))
    core.set_headless_for_thread(None)

    core.enter_scoped_headless()
    assert_true(
        is_headless_with(None, False, False, False, core.any_scoped_headless_active(), False)
    )
    core.exit_scoped_headless()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
