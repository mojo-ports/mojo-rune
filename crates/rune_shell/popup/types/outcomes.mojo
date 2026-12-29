# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/popup/types/outcomes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Outcome, fallback reason, dismissal reason, handle, and notification types for the popup host.

Deviations: Rust enums with payloads are structs with a tag field. `PopupOutcome` holds the
handle and the reason side by side, and `is_native()` says which one is meaningful. Rust `Option`
returns are split into a `has_*` check plus an accessor that is meaningful only when the check
passes. `PopupNotification` is one struct with a `PopupNotificationKind` tag and every payload
field; a field a kind does not use holds a zero value. Rust `#[non_exhaustive]` has no Mojo
equivalent and is not reproduced. Rust `Display` is `message()`. The `Error` impl has no Mojo
counterpart and is not ported.
"""

from rune_shell.popup.types.mod import (
    PopupAnchorRect,
    PopupId,
    PopupInputKind,
    PopupParent,
    PopupSerial,
)


enum PopupFallbackReason(Copyable, ImplicitlyCopyable, Equatable):
    """Typed reason a popup could not open natively (or reposition natively) and must degrade to
    in-window rendering."""

    case UnsupportedPlatform
    case UnsupportedBackend
    case MissingCompositorProtocol
    case ParentNotAvailable
    case ParentPopupNotMapped
    case ParentNotGrabbed
    case MissingSerial
    case StaleSerial
    case InvalidPlacement
    case NestingLimitExceeded
    case PopupLimitExceeded
    case RepositionUnsupported
    case NoSurfaceRenderer
    case UnsupportedFractionalScale
    case SurfaceCreationFailed
    case GrabNotTopmost
    case OffUiThread
    case BackendError

    def message(self) -> String:
        """Human-readable text for the reason (Rust `Display`)."""
        if self == PopupFallbackReason.UnsupportedPlatform:
            return "native anchored popups are not implemented on this platform"
        if self == PopupFallbackReason.UnsupportedBackend:
            return "native anchored popups are unsupported on this windowing backend"
        if self == PopupFallbackReason.MissingCompositorProtocol:
            return "compositor does not advertise wl_compositor and xdg_wm_base"
        if self == PopupFallbackReason.ParentNotAvailable:
            return "parent window surface is not currently available"
        if self == PopupFallbackReason.ParentPopupNotMapped:
            return "parent popup is missing or no longer open"
        if self == PopupFallbackReason.ParentNotGrabbed:
            return "grabbing nested popup requires a grabbed parent popup"
        if self == PopupFallbackReason.MissingSerial:
            return "grabbing popup requires a captured user-input serial"
        if self == PopupFallbackReason.StaleSerial:
            return "trigger input serial is stale or was rejected by the compositor"
        if self == PopupFallbackReason.InvalidPlacement:
            return "popup placement contains invalid coordinates or dimensions"
        if self == PopupFallbackReason.NestingLimitExceeded:
            return "popup nesting depth limit exceeded"
        if self == PopupFallbackReason.PopupLimitExceeded:
            return "maximum live popup count for this host exceeded"
        if self == PopupFallbackReason.RepositionUnsupported:
            return "compositor does not support xdg_popup.reposition (xdg_shell v3+)"
        if self == PopupFallbackReason.NoSurfaceRenderer:
            return "no live GPU device is available to render the popup surface"
        if self == PopupFallbackReason.UnsupportedFractionalScale:
            return "compositor lacks wp_viewporter for fractional popup scaling"
        if self == PopupFallbackReason.SurfaceCreationFailed:
            return "failed to create, configure, or present the popup GPU surface"
        if self == PopupFallbackReason.GrabNotTopmost:
            return "another grabbing popup is topmost on this display"
        if self == PopupFallbackReason.OffUiThread:
            return "native popup operation called off the UI display thread"
        return "native popup backend failed or lost its display connection"


enum PopupDismissReason(Copyable, ImplicitlyCopyable, Equatable):
    """Reason a popup closed or began dismissing."""

    case Programmatic
    case OutsideClick
    case Escape
    case ParentPopupDismissed
    case ParentDeactivated
    case ParentMoved
    case ParentResized
    case ParentClosed
    case CompositorDone
    case GrabRejected
    case SurfaceFailed
    case HostShutdown

    def should_restore_parent_focus(self) -> Bool:
        """True when dismissing for this reason should return keyboard focus to the parent window
        (provided the popup opted into focus restoration and no ancestor popup remains active)."""
        return not (
            self == PopupDismissReason.ParentDeactivated
            or self == PopupDismissReason.ParentClosed
            or self == PopupDismissReason.HostShutdown
        )


@fieldwise_init
struct PopupHandle(Copyable, ImplicitlyCopyable, Movable):
    """Lightweight handle referring to a popup owned by a popup host.

    Raw OS display and surface handles never escape the host; pass `id()` back to the owning host
    to update content, reposition, inspect, or dismiss.
    """

    var _id: PopupId
    var _parent: PopupParent
    var _grab_attached: Bool
    var _scale_factor: Float32

    def id(self) -> PopupId:
        return self._id

    def parent(self) -> PopupParent:
        return self._parent

    def grab_attached(self) -> Bool:
        """True when an explicit seat grab was attached before initial commit."""
        return self._grab_attached

    def scale_factor(self) -> Float32:
        """Parent logical-to-physical scale factor recorded when the popup was opened."""
        return self._scale_factor


@fieldwise_init
struct PopupOutcome(Copyable, ImplicitlyCopyable, Movable):
    """Result of opening a popup: a native handle, or a fallback reason.

    `is_native()` is True when `handle()` is meaningful. Otherwise `fallback_reason()` is.
    """

    var _is_native: Bool
    var _handle: PopupHandle
    var _reason: PopupFallbackReason

    @staticmethod
    def native(handle: PopupHandle) -> PopupOutcome:
        return PopupOutcome(
            True,
            handle,
            PopupFallbackReason.BackendError,
        )

    @staticmethod
    def fallback_in_window(reason: PopupFallbackReason) -> PopupOutcome:
        return PopupOutcome(
            False,
            PopupHandle(PopupId(0), PopupParent.root_window(), False, 1.0),
            reason,
        )

    def is_native(self) -> Bool:
        return self._is_native

    def handle(self) -> PopupHandle:
        """The handle; meaningful only when `is_native()`."""
        return self._handle

    def fallback_reason(self) -> PopupFallbackReason:
        """The fallback reason; meaningful only when not `is_native()`."""
        return self._reason


enum PopupNotificationKind(Copyable, ImplicitlyCopyable, Equatable):
    case Placed
    case Repositioned
    case RepositionUnsupported
    case FallbackRequired
    case Dismissed
    case KeyboardFocusChanged
    case RestoreParentFocus
    case SerialInvalidated
    case PointerButtonOnPopup


@fieldwise_init
struct PopupNotification(Copyable, ImplicitlyCopyable, Movable):
    """Lifecycle notification emitted by the host's poll and dismissal helpers for the owning
    window host or view layer to consume.

    Build one with the static constructors. Read only the fields the kind uses.
    """

    var _kind: PopupNotificationKind
    var _id: PopupId
    var _rect: PopupAnchorRect
    var _scale_factor: Float32
    var _configure_serial: UInt32
    var _token: UInt32
    var _fallback: PopupFallbackReason
    var _dismiss: PopupDismissReason
    var _focused: Bool
    var _serial: PopupSerial
    var _seat: UInt32
    var _pressed: Bool
    var _x: Float32
    var _y: Float32

    @staticmethod
    def _blank(kind: PopupNotificationKind, id: PopupId) -> PopupNotification:
        return PopupNotification(
            kind,
            id,
            PopupAnchorRect(0.0, 0.0, 0.0, 0.0),
            1.0,
            0,
            0,
            PopupFallbackReason.BackendError,
            PopupDismissReason.Programmatic,
            False,
            PopupSerial(0, 0, 0, PopupInputKind.Pointer),
            0,
            False,
            0.0,
            0.0,
        )

    @staticmethod
    def placed(
        id: PopupId, rect: PopupAnchorRect, scale_factor: Float32, configure_serial: UInt32
    ) -> PopupNotification:
        """Popup received a configure event and entered the mapped state."""
        var n = PopupNotification._blank(PopupNotificationKind.Placed, id)
        n._rect = rect
        n._scale_factor = scale_factor
        n._configure_serial = configure_serial
        return n

    @staticmethod
    def repositioned(
        id: PopupId,
        token: UInt32,
        rect: PopupAnchorRect,
        scale_factor: Float32,
        configure_serial: UInt32,
    ) -> PopupNotification:
        """Popup completed a token-matched reposition configure cycle."""
        var n = PopupNotification._blank(PopupNotificationKind.Repositioned, id)
        n._token = token
        n._rect = rect
        n._scale_factor = scale_factor
        n._configure_serial = configure_serial
        return n

    @staticmethod
    def reposition_unsupported(id: PopupId) -> PopupNotification:
        """Compositor does not support live `xdg_popup.reposition` (xdg_shell below v3)."""
        return PopupNotification._blank(PopupNotificationKind.RepositionUnsupported, id)

    @staticmethod
    def fallback_required(id: PopupId, reason: PopupFallbackReason) -> PopupNotification:
        """Popup surface could not commit; the caller should degrade to in-window rendering."""
        var n = PopupNotification._blank(PopupNotificationKind.FallbackRequired, id)
        n._fallback = reason
        return n

    @staticmethod
    def dismissed(id: PopupId, reason: PopupDismissReason) -> PopupNotification:
        """Popup surface was destroyed and reached the dismissed state."""
        var n = PopupNotification._blank(PopupNotificationKind.Dismissed, id)
        n._dismiss = reason
        return n

    @staticmethod
    def keyboard_focus_changed(id: PopupId, focused: Bool) -> PopupNotification:
        """Popup's own surface gained or lost keyboard focus."""
        var n = PopupNotification._blank(PopupNotificationKind.KeyboardFocusChanged, id)
        n._focused = focused
        return n

    @staticmethod
    def restore_parent_focus() -> PopupNotification:
        """The last focus-holding popup dismissed; focus should return to the parent window."""
        return PopupNotification._blank(
            PopupNotificationKind.RestoreParentFocus, PopupId(0)
        )

    @staticmethod
    def serial_invalidated(serial: PopupSerial) -> PopupNotification:
        """A trigger serial was rejected by the compositor and marked stale."""
        var n = PopupNotification._blank(
            PopupNotificationKind.SerialInvalidated, PopupId(0)
        )
        n._serial = serial
        return n

    @staticmethod
    def pointer_button_on_popup(
        id: PopupId,
        seat: UInt32,
        serial: UInt32,
        pressed: Bool,
        x: Float32,
        y: Float32,
    ) -> PopupNotification:
        """A pointer button press or release landed on the popup's native surface."""
        var n = PopupNotification._blank(PopupNotificationKind.PointerButtonOnPopup, id)
        n._seat = seat
        n._configure_serial = serial
        n._pressed = pressed
        n._x = x
        n._y = y
        return n

    def kind(self) -> PopupNotificationKind:
        return self._kind

    def id(self) -> PopupId:
        return self._id

    def rect(self) -> PopupAnchorRect:
        return self._rect

    def scale_factor(self) -> Float32:
        return self._scale_factor

    def configure_serial(self) -> UInt32:
        return self._configure_serial

    def token(self) -> UInt32:
        return self._token

    def fallback_reason(self) -> PopupFallbackReason:
        return self._fallback

    def dismiss_reason(self) -> PopupDismissReason:
        return self._dismiss

    def focused(self) -> Bool:
        return self._focused

    def serial(self) -> PopupSerial:
        return self._serial

    def seat(self) -> UInt32:
        return self._seat

    def pressed(self) -> Bool:
        return self._pressed

    def x(self) -> Float32:
        return self._x

    def y(self) -> Float32:
        return self._y
