# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/popup.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Facade for the popup shim (step 129.2). The Rust file is a glob re-export of rune_shell::popup;
# Mojo 1.3 has no `pub use`, so the public names ported so far are imported here explicitly.
# Not yet ported in rune_shell.popup (so not re-exported): PopupHost, the machine and retry items,
# and the platform backends.
"""Popup re-exports: PopupSpec, PopupPlacement, ResolvedPopupPlacement and the popup value types."""

from rune_shell.popup.mod import PopupSpec
from rune_shell.popup.placement import PopupPlacement, ResolvedPopupPlacement
from rune_shell.popup.types.mod import (
    MAX_POPUP_DEPTH,
    MAX_POPUPS_PER_HOST,
    MAX_NOTIFICATIONS_PER_HOST,
    MAX_POPUP_SHADOW_INSETS,
    CONSTRAINT_NONE,
    CONSTRAINT_SLIDE_X,
    CONSTRAINT_SLIDE_Y,
    CONSTRAINT_FLIP_X,
    CONSTRAINT_FLIP_Y,
    CONSTRAINT_RESIZE_X,
    CONSTRAINT_RESIZE_Y,
    CONSTRAINT_DEFAULT,
    CONSTRAINT_ALL,
    sanitize_shadow_insets,
    PopupId,
    PopupAnchorRect,
    PopupConstraintAdjustment,
    PopupGrabPolicy,
    PopupParent,
    PopupSerial,
)
