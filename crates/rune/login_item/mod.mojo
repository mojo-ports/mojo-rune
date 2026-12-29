# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/login_item.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Facade for the login_item shim (step 129.2). The Rust file is a glob re-export of rune_shell::login_item;
# Mojo 1.3 has no `pub use`, so every public name of rune_shell.login_item.mod is imported here explicitly.
"""Launch-at-login re-exports: status enum, options builder, validators and the headless backend."""

from rune_shell.login_item.mod import (
    MEMORY_ENV,
    DEFAULT_MEMORY_KEY,
    MACOS_AGENT_KEY_TAG,
    PLIST_SUFFIX,
    LoginItemStatus,
    status_name,
    status_is_enabled,
    status_is_supported,
    LoginItemOptions,
    LoginItemMemory,
    validate_app_id,
    validate_display_name,
    validate_arg,
    validate_macos_agent_plist,
    validate_explicit,
    memory_key,
    status_with,
    enable_with,
    disable_with,
    set_enabled_with,
    open_settings,
)
