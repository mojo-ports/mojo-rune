# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of lib.rs (step 124.5), pure part only: the click-link parsers and the non-Windows
`set_click_retention` no-op.

Ported: `click_from_url_with_scheme` (a thin wrapper over `protocol.parse_protocol_click`),
`click_from_url` (always None here: the Rust source returns a click only on Windows, and this
port targets macOS) and `set_click_retention` (returns 0 here, as the Rust non-Windows branch).

Not ported yet: `register`, `adopt`, `available`, `post`, `remove`, `delivered`, `remove_group`,
`prepare`, `on_click`, `set_badge`, `clear_badge`, `serve_activations`,
`wait_activation`, `app_focused`, `open_settings`, `bring_to_front`, and the permission handler
(`on_permission_change`, `deliver_permission`). They dispatch to the platform modules (`mac`,
`linux`, `windows`, `android`, `ios`, `web`) and to callbacks that run on other threads, so they
wait for 124.6 to 124.12 and for rune_thread.
"""

from rune_notify.model import Click
from rune_notify.protocol import parse_protocol_click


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
