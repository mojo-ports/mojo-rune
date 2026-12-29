# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/message_dialog.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Facade for `rune_shell.message_dialog`: re-exports every public name of the source module.

Mojo has no `pub use`, so each public name is imported explicitly. Private helpers (leading
underscore) are not re-exported.
"""

from rune_shell.message_dialog.mod import (
    MessageKind,
    MessageButtonRole,
    MessageButton,
    message_button,
    message_button_default,
    message_button_cancel,
    message_button_destructive,
    MessageResult,
    message_result_clicked,
    message_result_is_supported,
    MessageDialog,
    resolve_default_button_index,
    resolve_cancel_button_index,
    combined_body,
    message_dialog_is_supported,
    message_dialog_try_show,
    message_dialog_show,
)
