# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/open_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Open a local file or folder in its default application: QuickLook negotiation (partial port).

Step 121.13 (partial): only the macOS QLPreviewPanel negotiation decision functions of
open_path.rs (`quick_look_acquire`, `quick_look_post_acquire`, rust lines 536-590) are ported
here, because they are the part that the upstream inline test exercises. The rest of open_path.rs
(`open_path`, `reveal_path`, `open_paths_with`, the platform dispatch) is not ported yet.

Deviations: the Rust enums become structs with an integer tag (Mojo 1.3 has no enum payloads);
`QuickLookAcquire` tags are `UPDATE_CONTROLLER` and `MAKE_KEY_AND_ORDER_FRONT`; `QuickLookPostAcquire`
is a struct with `show` (True for Rust `Show`, False for `Reject`), `bring_to_front`, `order_out`
and `reason`. The `&'static str` reason is a `String` literal.
"""


comptime QUICK_LOOK_UPDATE_CONTROLLER = 0
comptime QUICK_LOOK_MAKE_KEY_AND_ORDER_FRONT = 1


struct QuickLookAcquire(Copyable, Movable):
    """First AppKit action on QLPreviewPanel after staging the current URL."""

    var tag: Int

    def __init__(out self, tag: Int):
        self.tag = tag


struct QuickLookPostAcquire(Copyable, Movable):
    """Follow-up action after inspecting QLPreviewPanel ownership.

    `show == True`: Rune owns the panel; `bring_to_front` is set. `show == False`: rejected;
    `order_out` says whether to reverse a `makeKeyAndOrderFront` on a hidden panel, and `reason`
    is the diagnostic text.
    """

    var show: Bool
    var bring_to_front: Bool
    var order_out: Bool
    var reason: String

    def __init__(
        out self,
        show: Bool,
        bring_to_front: Bool,
        order_out: Bool,
        reason: String,
    ):
        self.show = show
        self.bring_to_front = bring_to_front
        self.order_out = order_out
        self.reason = reason


def quick_look_acquire(was_visible: Bool) -> QuickLookAcquire:
    """A hidden panel is ordered front first; a visible one gets `updateController` first."""
    if was_visible:
        return QuickLookAcquire(QUICK_LOOK_UPDATE_CONTROLLER)
    return QuickLookAcquire(QUICK_LOOK_MAKE_KEY_AND_ORDER_FRONT)


def quick_look_post_acquire(
    was_visible: Bool,
    accepted: Bool,
    matches_data_source: Bool,
    has_data_source: Bool,
    has_controller: Bool,
) -> QuickLookPostAcquire:
    if accepted and matches_data_source:
        return QuickLookPostAcquire(True, was_visible, False, String())
    var reason: String
    if has_data_source and not matches_data_source:
        reason = "QLPreviewPanel is owned by another controller's data source"
    elif has_controller:
        reason = "QLPreviewPanel is owned by another controller"
    else:
        reason = "QLPreviewPanel did not accept Rune as controller"
    return QuickLookPostAcquire(False, False, not was_visible, reason)
