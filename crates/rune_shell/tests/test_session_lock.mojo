# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/session_lock.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Session lock tests (step 121.25, part of the session_lock.mojo owner; not ported yet).

Ported (0 of the 1 upstream test of step 121.25):
- none.

Not ported: `lean_shortcuts_preserves_validates_and_drains_startup_errors` (session_lock.rs,
inline `mod tests`). It needs the shortcut hub and core (`lean_shortcuts::new_core`, `new_hub`,
`attach`, `register`, `fire`, `fire_phase`, `fire_double_press`, `allow_unmodified`), the
`Shortcut`/`Trigger`/`ShortcutError` types from rune_el (Codex-owned directory), and the
`ErasedShortcutHandler` callbacks, which are closures and trait objects in Rust and have no Mojo 1.3
form. It is blocked by step 121.22 (shortcuts service engine, unported) and step 120.4
(native_menu hub). Session lock logic in this part is also not ported, so there is nothing to test yet.
"""

from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
