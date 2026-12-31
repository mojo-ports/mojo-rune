# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/settings.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of settings.rs (step 124.3): URL formatting, error type and platform dispatch helpers
for opening the system's notification settings page.

Ported as pure functions: `OpenSettingsError`, `open_settings_supported`, `is_headless_with`,
`percent_encode_query_value`, `macos_settings_url`, `macos_settings_candidates`,
`windows_shell_execute_ok`, `select_ios_settings_url`, `android_settings_intents`,
`android_settings_intent_action`, `android_settings_intent_flags`.

Headless state: `NotifySettingsState` holds the upstream statics (`HEADLESS`,
`OPEN_SETTINGS_REQUESTS`) and the thread-local override as explicit fields; the caller passes
the `rune_core` `HeadlessState` and the env lookup is done in `is_headless`. `in_unit_test`
(upstream `cfg!(test)`) is always False here.

Callbacks: `dispatch_macos_open_settings` takes a `SettingsUrlOpener` trait value instead of a
closure. Not ported: `dispatch_android_open_settings` (same pattern, not yet needed).
- `unsupported_for_platform` is per-target; this port targets macOS only.

Differences from the Rust source: `Option<&str>` is `Optional[String]`; `trim` is limited to
ASCII whitespace; `char::is_control` is checked on bytes (ASCII C0, DEL and the UTF-8 form
of U+0080..U+009F).
"""

from rune_core.env import var_
from rune_core.headless import HeadlessState


comptime MEMORY_ENV: String = "RUNE_NOTIFY"

comptime MACOS_SETTINGS_URL: String = (
    "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
)
comptime WINDOWS_SETTINGS_URI: String = "ms-settings:notifications"
comptime ANDROID_ACTION_APP_NOTIFICATION_SETTINGS: String = (
    "android.settings.APP_NOTIFICATION_SETTINGS"
)
comptime ANDROID_EXTRA_APP_PACKAGE: String = "android.provider.extra.APP_PACKAGE"
comptime ANDROID_ACTION_APPLICATION_DETAILS_SETTINGS: String = (
    "android.settings.APPLICATION_DETAILS_SETTINGS"
)

comptime API_NOTIFICATION_CHANNELS: Int = 26
comptime INTENT_FLAG_ACTIVITY_NEW_TASK: Int = 0x1000_0000

comptime ANDROID_INTENT_APP_NOTIFICATION_SETTINGS: Int = 0
comptime ANDROID_INTENT_APPLICATION_DETAILS_SETTINGS: Int = 1

comptime _HEX: String = "0123456789ABCDEF"


struct OpenSettingsError(Copyable, Movable):
    """Why opening the system's notification settings failed.

    `unsupported` True: the platform has no settings page to open (`Unsupported`); False: the
    OS refused or failed (`Failed`). `why` is the detail text.
    """

    var unsupported: Bool
    var why: String

    def __init__(out self, unsupported: Bool, var why: String):
        self.unsupported = unsupported
        self.why = why^

    def is_unsupported(self) -> Bool:
        return self.unsupported

    def message(self) -> String:
        """The Rust `Display` text."""
        if self.unsupported:
            return "notification settings unsupported: " + self.why
        return "failed to open notification settings: " + self.why


def open_settings_supported() -> Bool:
    """True on macOS, Windows, iOS and Android; False on Linux, web and elsewhere."""
    return True


def is_headless_with(
    local: Optional[Bool],
    in_unit_test: Bool,
    process_headless: Bool,
    core_headless: Bool,
    core_scoped_active: Bool,
    env_memory: Bool,
) -> Bool:
    """Headless recording decision: a thread-local override wins, else any headless source."""
    if local:
        return local.value()
    return (
        in_unit_test
        or process_headless
        or core_headless
        or core_scoped_active
        or env_memory
    )


struct NotifySettingsState(Movable):
    """Upstream's statics `HEADLESS` and `OPEN_SETTINGS_REQUESTS` and the thread-local
    override, as one value the owner passes explicitly (as in `rune_core.headless`)."""

    var headless: Bool
    var open_settings_requests: Int
    var thread_override: Optional[Bool]

    def __init__(out self):
        self.headless = False
        self.open_settings_requests = 0
        self.thread_override = None

    def set_headless(mut self, headless: Bool):
        """Latches process-wide notification headless mode."""
        self.headless = headless

    def is_headless(self, core: HeadlessState) -> Bool:
        """Recording decision: the thread override, else the process latch, the `rune_core`
        headless state or `RUNE_NOTIFY=memory`."""
        var env_memory = False
        var mode = var_(MEMORY_ENV)
        if mode:
            env_memory = mode.value() == "memory"
        return is_headless_with(
            self.thread_override,
            False,
            self.headless,
            core.is_headless(),
            core.any_scoped_headless_active(),
            env_memory,
        )

    def take_open_settings_requests(mut self) -> Int:
        """Returns the number of recorded open-settings calls and resets the count."""
        var n = self.open_settings_requests
        self.open_settings_requests = 0
        return n

    def record_open_settings_request(mut self):
        self.open_settings_requests += 1

    def open_settings_headless(mut self, core: HeadlessState) -> Bool:
        """Headless branch of upstream `open_settings`: records the request and returns True.
        Returns False when not headless; the live `open_settings_system` path is platform FFI
        and is not ported."""
        if not self.is_headless(core):
            return False
        self.record_open_settings_request()
        return True

    def swap_headless_for_thread(mut self, headless: Optional[Bool]) -> Optional[Bool]:
        """Replaces the thread override and returns the previous one."""
        var prev = self.thread_override
        self.thread_override = headless
        return prev


def _is_unreserved(b: UInt8) -> Bool:
    return (
        (b >= 48 and b <= 57)
        or (b >= 65 and b <= 90)
        or (b >= 97 and b <= 122)
        or b == 45
        or b == 46
        or b == 95
        or b == 126
    )


def percent_encode_query_value(value: String) -> String:
    """Percent-encodes `value`, keeping RFC 3986 unreserved characters as they are."""
    var hex = _HEX.as_bytes()
    var buf = List[UInt8]()
    for b in value.as_bytes():
        if _is_unreserved(b):
            buf.append(b)
        else:
            buf.append(37)  # '%'
            buf.append(hex[Int(b >> 4)])
            buf.append(hex[Int(b & 0x0F)])
    return String(unsafe_from_utf8=Span(buf))


def _trim_ascii(s: String) -> String:
    var b = s.as_bytes()
    var start = 0
    var end = len(b)
    while start < end and (b[start] == 32 or (b[start] >= 9 and b[start] <= 13)):
        start += 1
    while end > start and (b[end - 1] == 32 or (b[end - 1] >= 9 and b[end - 1] <= 13)):
        end -= 1
    return String(unsafe_from_utf8=Span(b[start:end]))


def _has_control(s: String) -> Bool:
    """A NUL, ASCII C0 or DEL byte, or the UTF-8 form of U+0080..U+009F (C2 80..C2 9F)."""
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] < 32 or b[i] == 127:
            return True
        if b[i] == 194 and i + 1 < len(b) and b[i + 1] >= 128 and b[i + 1] <= 159:
            return True
    return False


def macos_settings_url(bundle_id: Optional[String]) -> String:
    """The System Settings URL: per-app when `bundle_id` is a clean non-empty value, else the
    Notifications pane."""
    if not bundle_id:
        return MACOS_SETTINGS_URL
    var raw = bundle_id.value()
    var trimmed = _trim_ascii(raw)
    if trimmed.byte_length() == 0 or _has_control(trimmed):
        return MACOS_SETTINGS_URL
    return MACOS_SETTINGS_URL + "?id=" + percent_encode_query_value(trimmed)


def macos_settings_candidates(bundle_id: Optional[String]) -> List[String]:
    """Candidate URLs in preference order: the per-app URL, then the Notifications pane."""
    var specific = macos_settings_url(bundle_id)
    var out = List[String]()
    out.append(specific)
    if specific != MACOS_SETTINGS_URL:
        out.append(MACOS_SETTINGS_URL)
    return out^


trait SettingsUrlOpener:
    """The platform hook that opens one settings URL (upstream closure `open_url`)."""

    def open_url(mut self, url: String) -> Optional[OpenSettingsError]:
        """None when the URL opened; the error otherwise."""
        ...


def dispatch_macos_open_settings[
    O: SettingsUrlOpener
](bundle_id: Optional[String], mut opener: O) -> Optional[OpenSettingsError]:
    """Tries each candidate in order; stops at the first success or at an Unsupported error.
    Returns None on success, else the error (the last one, or the Unsupported one)."""
    var candidates = macos_settings_candidates(bundle_id)
    var last = Optional[OpenSettingsError]()
    for url in candidates:
        var err = opener.open_url(url)
        if not err:
            return None
        if err.value().is_unsupported():
            return err^
        last = err^
    if last:
        return last^
    return OpenSettingsError(False, "no notification settings URL candidate succeeded")


def windows_shell_execute_ok(code: Int) -> Bool:
    """Win32 `ShellExecuteW` returns a value above 32 on success."""
    return code > 32


def select_ios_settings_url(
    notification_settings_url: Optional[String], app_settings_url: Optional[String]
) -> Optional[String]:
    """The iOS 16+ notification settings URL when non-empty, else the app settings URL."""
    if notification_settings_url and notification_settings_url.value().byte_length() > 0:
        return notification_settings_url
    if app_settings_url and app_settings_url.value().byte_length() > 0:
        return app_settings_url
    return None


def android_settings_intents(api_level: Int) -> List[Int]:
    """Candidate Android settings intents for `api_level`; API 26+ tries the notification page
    first, then app details. Older APIs go straight to app details."""
    var out = List[Int]()
    if api_level >= API_NOTIFICATION_CHANNELS:
        out.append(ANDROID_INTENT_APP_NOTIFICATION_SETTINGS)
    out.append(ANDROID_INTENT_APPLICATION_DETAILS_SETTINGS)
    return out^


def android_settings_intent_action(intent: Int) -> String:
    if intent == ANDROID_INTENT_APP_NOTIFICATION_SETTINGS:
        return ANDROID_ACTION_APP_NOTIFICATION_SETTINGS
    return ANDROID_ACTION_APPLICATION_DETAILS_SETTINGS


def android_settings_intent_flags(from_activity: Bool) -> Int:
    """Adds FLAG_ACTIVITY_NEW_TASK when starting from a non-Activity context."""
    if from_activity:
        return 0
    return INTENT_FLAG_ACTIVITY_NEW_TASK
