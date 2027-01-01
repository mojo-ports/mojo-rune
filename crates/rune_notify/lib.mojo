# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of lib.rs (step 124.5), pure part only: the click-link parsers and the no-op paths of the
cross-platform API for targets other than Windows, Linux, Android and iOS (this port targets
macOS).

Ported: `click_from_url_with_scheme` (a thin wrapper over `protocol.parse_protocol_click`),
`click_from_url` (always None here: the Rust source returns a click only on Windows),
`set_click_retention` (returns 0, as the Rust non-Windows branch), `register` and `adopt` (no-ops
returning Ok), `set_badge` and `clear_badge` (false, not iOS), `serve_activations` (Ok, not
Windows) and `wait_activation` (None, not Windows).

Ported with the macOS bundle check: `available` (`mac.bundled`), and `post` and `remove`, which
return false and do nothing while the process is not bundled. A bundled `post` or `remove` raises,
since the UNUserNotificationCenter path is not ported yet.

Ported with the bundle check: `delivered` and `remove_group`, unbundled paths only (empty list and
no-op). A bundled call raises.

Not ported yet: `prepare`, `on_click`,
`app_focused`, `open_settings`, `bring_to_front`, and the permission handler
(`on_permission_change`, `deliver_permission`). They dispatch to the platform modules (`mac`,
`linux`, `windows`, `android`, `ios`, `web`) and to callbacks that run on other threads, so they
wait for 124.6 to 124.12 and for rune_thread.
"""

from rune_notify.image import Dur
from rune_notify.mac import bundled
from rune_notify.model import Click, DeliveredNotification, Identity, Notification
from rune_notify.protocol import parse_protocol_click


def available() -> Bool:
    """Rust `available`: on this macOS port, the process runs from a `.app` bundle."""
    return bundled()


def post(n: Notification) raises -> Bool:
    """Rust `post`: false, without posting, when the process is not bundled."""
    if not available():
        return False
    raise Error("post: the bundled UNUserNotificationCenter path is not ported yet")


def remove(ids: List[String]) raises:
    """Rust `remove`: a no-op when `ids` is empty or the process is not bundled."""
    if len(ids) == 0 or not available():
        return
    raise Error("remove: the bundled UNUserNotificationCenter path is not ported yet")


def delivered(cb: def(List[DeliveredNotification]) thin -> None) raises:
    """Rust `delivered`: reports the notifications still in the notification center. Unbundled,
    `cb` gets an empty list at once. Bundled, the UNUserNotificationCenter path is not ported yet."""
    if not available():
        cb(List[DeliveredNotification]())
        return
    raise Error("delivered: the bundled UNUserNotificationCenter path is not ported yet")


def remove_group(group: String) raises:
    """Rust `remove_group`: a no-op for an empty group or when the process is not bundled."""
    if group == "" or not available():
        return
    raise Error("remove_group: the bundled UNUserNotificationCenter path is not ported yet")


def click_from_url_with_scheme(url: String, scheme: String) -> Optional[Click]:
    """Parses `<scheme>://notification/<id>?<info>` against an explicit `scheme`, without reading
    the process's adopted scheme. Returns None for a malformed link or an invalid scheme."""
    return parse_protocol_click(url, scheme)


def click_from_url(url: String) -> Optional[Click]:
    """The click a notification link stands for when `url` is this app's. Elsewhere than
    Windows, a click never arrives as a link, so this is always None."""
    _ = url
    return None


def set_click_retention(max: Int) -> Int:
    """Rust `set_click_retention`. Only Windows tracks toasts, so elsewhere this does nothing and
    returns 0 (the applied limit on Windows)."""
    _ = max
    return 0


def register(identity: Identity):
    """Rust `register`. Only Android, Linux and Windows record the identity; elsewhere it is a
    no-op that returns Ok, so this returns nothing."""
    _ = identity


def adopt(identity: Identity):
    """Rust `adopt`. Only Windows reads the identity; elsewhere a no-op that returns Ok."""
    _ = identity


def set_badge(count: UInt32) -> Bool:
    """Rust `set_badge`. Only iOS sets the badge count; elsewhere this returns false."""
    _ = count
    return False


def clear_badge() -> Bool:
    """Rust `clear_badge`: `set_badge(0)`."""
    return set_badge(0)


def serve_activations(clsid: String):
    """Rust `serve_activations`. Only Windows serves the toast activator; elsewhere a no-op that
    returns Ok."""
    _ = clsid


def wait_activation(clsid: String, timeout: Dur) -> Optional[Click]:
    """Rust `wait_activation`. Only Windows waits for a toast activation; elsewhere None."""
    _ = (clsid, timeout)
    return None
