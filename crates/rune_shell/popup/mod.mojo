# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/popup.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Out-of-window anchored popup hosting. This module holds `PopupSpec`, the builder descriptor
for opening a popup.

Deviations: upstream `PopupSpec` lives in `popup/types.rs`. It is ported here because it needs
`PopupPlacement` from `rune_shell.popup.placement`, and that module imports the types, so the
two cannot both be in the types module. The module-declaration list of popup.rs (`actions`,
`host`, `machine`, `retry`, the platform backends, `x11`, `wayland`, `win32`) and the re-exports
of `PopupHost` and the machine and retry items are not ported here. Those parts are not in the
tree yet. Import the other popup items from their own modules.
"""

from rune_shell.popup.placement import PopupPlacement
from rune_shell.popup.types.mod import (
    PopupAnchorRect,
    PopupGrabPolicy,
    PopupId,
    PopupParent,
    PopupSerial,
    sanitize_shadow_insets,
)


struct PopupSpec(Copyable, Movable):
    """Complete builder descriptor for opening an anchored popup (PopupHost::open)."""

    var _parent: PopupParent
    var _placement: PopupPlacement
    var _grab: PopupGrabPolicy
    var _trigger_serial: Optional[PopupSerial]
    var _return_focus_on_dismiss: Bool
    var _dismiss_on_outside_click: Bool
    var _dismiss_on_escape: Bool
    var _dismiss_on_parent_deactivate: Bool
    var _passive: Bool
    var _native_shadow: Bool
    var _shadow_insets: Float32
    var _usable_area: Optional[PopupAnchorRect]

    def __init__(out self, placement: PopupPlacement):
        """Popup anchored directly to the parent window."""
        self._parent = PopupParent.root_window()
        self._placement = placement
        self._grab = PopupGrabPolicy.NoGrab
        self._trigger_serial = None
        self._return_focus_on_dismiss = True
        self._dismiss_on_outside_click = True
        self._dismiss_on_escape = True
        self._dismiss_on_parent_deactivate = True
        self._passive = False
        self._native_shadow = True
        self._shadow_insets = 0.0
        self._usable_area = None

    @staticmethod
    def nested(parent_popup: PopupId, placement: PopupPlacement) -> PopupSpec:
        """Popup anchored to parent_popup."""
        return PopupSpec(placement).parent(PopupParent.popup(parent_popup))

    def parent(var self, parent: PopupParent) -> PopupSpec:
        self._parent = parent
        return self^

    def grab(var self, policy: PopupGrabPolicy) -> PopupSpec:
        self._grab = policy
        return self^

    def trigger_serial(var self, serial: PopupSerial) -> PopupSpec:
        self._trigger_serial = serial
        return self^

    def return_focus_on_dismiss(var self, restore: Bool) -> PopupSpec:
        self._return_focus_on_dismiss = restore
        return self^

    def dismiss_on_outside_click(var self, dismiss: Bool) -> PopupSpec:
        self._dismiss_on_outside_click = dismiss
        return self^

    def dismiss_on_escape(var self, dismiss: Bool) -> PopupSpec:
        self._dismiss_on_escape = dismiss
        return self^

    def dismiss_on_parent_deactivate(var self, dismiss: Bool) -> PopupSpec:
        self._dismiss_on_parent_deactivate = dismiss
        return self^

    def passive(var self, passive: Bool) -> PopupSpec:
        """Click-through tooltip or hover card (ignores pointer events)."""
        self._passive = passive
        return self^

    def native_shadow(var self, enabled: Bool) -> PopupSpec:
        self._native_shadow = enabled
        return self^

    def shadow_insets(var self, pts: Float32) -> PopupSpec:
        """Transparent backing margin in logical points; sanitized by sanitize_shadow_insets."""
        self._shadow_insets = sanitize_shadow_insets(pts)
        return self^

    def usable_area(var self, area: PopupAnchorRect) -> PopupSpec:
        self._usable_area = area
        return self^

    def get_parent(self) -> PopupParent:
        return self._parent

    def placement(self) -> PopupPlacement:
        return self._placement

    def grab_policy(self) -> PopupGrabPolicy:
        return self._grab

    def get_trigger_serial(self) -> Optional[PopupSerial]:
        return self._trigger_serial

    def restores_parent_focus(self) -> Bool:
        return self._return_focus_on_dismiss

    def dismisses_on_outside_click(self) -> Bool:
        return self._dismiss_on_outside_click

    def dismisses_on_escape(self) -> Bool:
        return self._dismiss_on_escape

    def dismisses_on_parent_deactivate(self) -> Bool:
        return self._dismiss_on_parent_deactivate

    def is_passive(self) -> Bool:
        return self._passive

    def has_native_shadow(self) -> Bool:
        return self._native_shadow

    def get_shadow_insets(self) -> Float32:
        return self._shadow_insets

    def get_usable_area(self) -> Optional[PopupAnchorRect]:
        return self._usable_area
