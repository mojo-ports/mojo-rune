# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate root of rune_shell: the crate-level login-item aliases and the module list.

Deviations (step 121.2): the `pub mod` declarations and the `pub use` re-exports of lib.rs are
not ported as a module tree (Mojo imports are absolute, e.g. `from rune_shell.login_item.mod
import ...`). Only the crate-root aliases `login_item_status` and `set_login_item` are here. They
take the headless flag and the memory backend explicitly, since `headless()` and the process-wide
memory are not globals in the port. The other modules of lib.rs (`clipboard`, `credentials`,
`desktop_pointer`, `drag_out`, `file_dialog`, `handoff`, `jump_list`, `native_menu`, `native_view`,
`open_path`, `popup`, `popup_menu`, `power`, `privacy`, `print`, `session_lock`, `share`,
`shortcuts`, `spotlight`, `system_material`, `taskbar`, `tray`) belong to their own parts.
"""

from rune_shell.login_item.mod import (
    LoginItemMemory,
    LoginItemOptions,
    LoginItemStatus,
    set_enabled_with,
    status_with,
)


def login_item_status(
    headless: Bool, mut memory: LoginItemMemory, ambient_app_id: Optional[String]
) -> LoginItemStatus:
    # Crate-root alias for login_item::status (default options).
    return status_with(LoginItemOptions(), headless, memory, ambient_app_id)


def set_login_item(
    enabled: Bool,
    headless: Bool,
    mut memory: LoginItemMemory,
    ambient_app_id: Optional[String],
) raises -> LoginItemStatus:
    # Crate-root alias for login_item::set_enabled (default options).
    return set_enabled_with(enabled, LoginItemOptions(), headless, memory, ambient_app_id)
