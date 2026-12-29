# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/privacy/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OS privacy permission types, System Settings pane URIs and headless state (partial port).

Step 121.19 (partial): ported are the enums (as Int tags), `is_granted`/`is_supported`, the
pane-from-permission mapping, `macos_settings_uri`, `windows_settings_uri`,
`open_settings_supported` (macOS build: True), and the headless backend (`HeadlessPrivacy`).
Not ported: the live macOS and Windows paths (`status_live`, `request_live`,
`open_system_settings_live`), which query TCC/AVFoundation or launch System Settings, and the
`headless()` environment check: the port is always headless.

Deviations: Rust enums become Int tags (`PERM_*`, `STATUS_*`, `PANE_*`) because Mojo 1.3 has no enum
payloads. The process-wide headless `Mutex` state becomes an explicit `HeadlessPrivacy` value the
caller owns. `request` takes no callback (Mojo 1.3 has no closures): it returns the resulting status.
`PrivacyError` is not modelled; `open_system_settings` returns Bool.
"""

comptime PERM_ACCESSIBILITY = 0
comptime PERM_SCREEN_RECORDING = 1
comptime PERM_INPUT_MONITORING = 2
comptime PERM_MICROPHONE = 3
comptime PERM_CAMERA = 4

comptime STATUS_NOT_DETERMINED = 0
comptime STATUS_GRANTED = 1
comptime STATUS_DENIED = 2
comptime STATUS_RESTRICTED = 3
comptime STATUS_UNSUPPORTED = 4

comptime PANE_ACCESSIBILITY = 0
comptime PANE_SCREEN_RECORDING = 1
comptime PANE_INPUT_MONITORING = 2
comptime PANE_MICROPHONE = 3
comptime PANE_CAMERA = 4
comptime PANE_STORAGE = 5


def status_is_granted(status: Int) -> Bool:
    return status == STATUS_GRANTED


def status_is_supported(status: Int) -> Bool:
    return status != STATUS_UNSUPPORTED


def pane_from_permission(permission: Int) -> Int:
    """Returns the System Settings pane for `permission`."""
    return permission


def macos_settings_uri(pane: Int) -> String:
    if pane == PANE_ACCESSIBILITY:
        return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    if pane == PANE_SCREEN_RECORDING:
        return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    if pane == PANE_INPUT_MONITORING:
        return "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    if pane == PANE_MICROPHONE:
        return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
    if pane == PANE_CAMERA:
        return "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
    return "x-apple.systempreferences:com.apple.settings.Storage"


def windows_settings_uri(pane: Int) -> String:
    """Windows deep-link for `pane`, or "" when Windows has no equivalent (Rust `None`)."""
    if pane == PANE_MICROPHONE:
        return "ms-settings:privacy-microphone"
    if pane == PANE_CAMERA:
        return "ms-settings:privacy-webcam"
    if pane == PANE_STORAGE:
        return "ms-settings:storagesense"
    return ""


def open_settings_supported(pane: Int) -> Bool:
    """Port targets macOS, where every pane has a deep-link."""
    return True


struct HeadlessPrivacy(Movable):
    """Headless privacy state: statuses, request results and recorded settings opens."""

    var statuses: Dict[Int, Int]
    var request_results: Dict[Int, Int]
    var open_requests: List[Int]

    def __init__(out self):
        self.statuses = Dict[Int, Int]()
        self.request_results = Dict[Int, Int]()
        self.open_requests = List[Int]()

    def set_status(mut self, permission: Int, status: Int):
        self.statuses[permission] = status

    def set_request_result(mut self, permission: Int, status: Int):
        self.request_results[permission] = status

    def clear_status(mut self, permission: Int) raises:
        if permission in self.statuses:
            _ = self.statuses.pop(permission)
        if permission in self.request_results:
            _ = self.request_results.pop(permission)

    def clear_state(mut self):
        self.statuses.clear()
        self.request_results.clear()
        self.open_requests.clear()

    def status(self, permission: Int) raises -> Int:
        if permission in self.statuses:
            return self.statuses[permission]
        return STATUS_UNSUPPORTED

    def request(mut self, permission: Int) raises -> Int:
        """Resolves a request: a set request result is stored as the status and returned."""
        if permission in self.request_results:
            var answer = self.request_results[permission]
            self.statuses[permission] = answer
            return answer
        return self.status(permission)

    def open_system_settings(mut self, pane: Int) -> Bool:
        self.open_requests.append(pane)
        return True

    def open_privacy_settings(mut self, permission: Int) -> Bool:
        return self.open_system_settings(pane_from_permission(permission))

    def take_open_settings_requests(mut self) -> List[Int]:
        var out = self.open_requests.copy()
        self.open_requests.clear()
        return out^
