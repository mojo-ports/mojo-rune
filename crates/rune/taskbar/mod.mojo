# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/taskbar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Facade for the taskbar shim (step 129.2). The Rust file is a glob re-export of rune_shell::taskbar;
# Mojo 1.3 has no `pub use`, so every public name of rune_shell.taskbar.mod is imported here explicitly.
"""Taskbar re-exports: AppBadgeError, its text constants and the non-platform badge helpers."""

from rune_shell.taskbar.mod import (
    APP_BADGE_UNSUPPORTED_TEXT,
    APP_BADGE_NOT_MAIN_THREAD_TEXT,
    APP_BADGE_NO_APPLICATION_TEXT,
    AppBadgeError,
    app_badge_error_text,
    set_badge_unsupported,
)
