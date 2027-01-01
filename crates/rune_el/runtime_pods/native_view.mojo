# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime_pods/native_view.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hosted native-view identity, placement and the keyboard focus handoff state machine (part 89.20).

Not ported, with reasons: `NativeViewId::next` (process-wide atomic counter; no thread-safe global
in this port). `NativeViewFocus` is ported in full. `FocusInbox` is ported without its wake callback:
the wake `Rc<dyn Fn>` cannot be stored, so `push` sets a flag that the host reads with `take_wake`.
`NativeViewDraw` is generic over its occluder type `O`. Its `Weak<dyn Any>` handle is replaced by
`NativeViewWeak`, an explicit handle that holds the `NativeViewId` and a liveness flag, because Mojo
cannot name a `dyn Any` target for `rune_port_rt.arc.Weak`.
"""

from rune_motion.props import NodeId

enum NativeViewPlacement(Copyable, ImplicitlyCopyable, Equatable):
    """Where a hosted `NativeView` composites relative to Rune's canvas."""

    case Above
    """Hosted above Rune's canvas (default)."""
    case Under
    """Hosted beneath Rune's canvas so Rune's UI and glass draw over it."""


struct NativeViewId(Copyable, ImplicitlyCopyable, Equatable):
    """Stable identifier for a `NativeView` slot. Raw value is always non-zero."""

    var raw: UInt64

    def __init__(out self, raw: UInt64):
        self.raw = raw

    @staticmethod
    def from_raw(raw: UInt64) -> Optional[NativeViewId]:
        if raw == 0:
            return Optional[NativeViewId](None)
        return Optional[NativeViewId](NativeViewId(raw))

    def get(self) -> UInt64:
        return self.raw

    def __eq__(self, other: Self) -> Bool:
        return self.raw == other.raw

    def __ne__(self, other: Self) -> Bool:
        return self.raw != other.raw


enum FocusDir(Copyable, ImplicitlyCopyable, Equatable):
    """Direction of keyboard traversal when entering or leaving a hosted `NativeView`."""

    case Forward
    case Backward

    @staticmethod
    def from_back(back: Bool) -> FocusDir:
        if back:
            return FocusDir.Backward
        return FocusDir.Forward

    def is_backward(self) -> Bool:
        return self == FocusDir.Backward


union KeyboardOwner(Copyable, ImplicitlyCopyable):
    """Logical owner of the window's platform first responder."""

    case Rune()
    case Hosted(NativeViewId, Bool)
    """A hosted slot, with `confirmed` once it has confirmed it holds first responder."""


union ResponderCommand(Copyable, ImplicitlyCopyable):
    """Deferred platform first-responder command emitted by Rune."""

    case Enter(NativeViewId, FocusDir, UInt64)
    """Give first responder to `view`'s first (`Forward`) or last (`Backward`) key view."""
    case Reclaim(Optional[NativeViewId])
    """Restore first responder to Rune's main content view."""


union PlatformFocusEvent(Copyable, ImplicitlyCopyable):
    """Inbound focus notification from a hosted platform view back to Rune's runtime."""

    case Entered(NativeViewId, UInt64)
    case Refused(NativeViewId, UInt64)
    case ClickedIn(NativeViewId)
    case TabbedOut(NativeViewId, FocusDir)


struct NativeViewRoundedClip(Copyable, ImplicitlyCopyable):
    """Nearest enclosing rounded clip affecting a hosted native view, in physical pixels."""

    var rect: SIMD[DType.float32, 4]
    """Clip box [x, y, width, height] from the window's top left."""
    var radii: SIMD[DType.float32, 4]
    """Corner radii [top_left, top_right, bottom_right, bottom_left]."""

    def __init__(out self, rect: SIMD[DType.float32, 4], radii: SIMD[DType.float32, 4]):
        self.rect = rect
        self.radii = radii


struct NativeViewFocus(Copyable, Movable):
    """Per-window keyboard focus handoff state machine (stored inside `KeyboardState`)."""

    var owner: KeyboardOwner
    var seq: UInt64
    var next_entry_dir: FocusDir
    var syncing_from_platform: Bool
    var pending: Optional[ResponderCommand]

    def __init__(out self):
        self.owner = KeyboardOwner.Rune()
        self.seq = 0
        self.next_entry_dir = FocusDir.Forward
        self.syncing_from_platform = False
        self.pending = Optional[ResponderCommand](None)

    def current_owner(self) -> KeyboardOwner:
        return self.owner

    def set_next_entry_dir(mut self, dir: FocusDir):
        """Sets the traversal direction for the very next focus entry into a hosted native view."""
        self.next_entry_dir = dir

    def _take_next_entry_dir(mut self) -> FocusDir:
        var d = self.next_entry_dir
        self.next_entry_dir = FocusDir.Forward
        return d

    def suppresses_default_ring(self, view: NativeViewId) -> Bool:
        """Whether Rune's default focus ring is suppressed on `view` (it has confirmed ownership)."""
        if self.owner_hosted_view().__bool__():
            var cur = self.owner_hosted_view().value()
            return cur == view and self.owner_confirmed()
        return False

    def take_command(mut self) -> Optional[ResponderCommand]:
        """Takes the pending deferred command, leaving `None`."""
        var p = self.pending.copy()
        self.pending = Optional[ResponderCommand](None)
        return p

    def set_syncing_from_platform(mut self, active: Bool):
        self.syncing_from_platform = active

    def _next_seq(mut self) -> UInt64:
        self.seq += 1
        return self.seq

    def owner_hosted_view(self) -> Optional[NativeViewId]:
        """The hosted slot that owns the keyboard, or `None` when Rune does."""
        match self.owner:
            case KeyboardOwner.Hosted(view, _):
                return Optional[NativeViewId](view)
            case _:
                return Optional[NativeViewId](None)

    def owner_confirmed(self) -> Bool:
        match self.owner:
            case KeyboardOwner.Hosted(_, confirmed):
                return confirmed
            case _:
                return False

    def reconcile(
        mut self, focused_view: Optional[NativeViewId], moved: Bool, keep_entry: Bool
    ):
        """Reconciles platform keyboard ownership with Rune's newly settled focused element.

        `focused_view` is the occupied, reachable slot on the focused node, or `None`.
        `moved` is whether Rune's focus path changed. `keep_entry` is True on passive re-syncs.
        """
        var dir = self._take_next_entry_dir()
        if self.syncing_from_platform:
            return
        if focused_view.__bool__():
            var next = focused_view.value()
            var cur = self.owner_hosted_view()
            if cur.__bool__() and cur.value() == next:
                # Same slot kept focus on a passive commit: leave subview focus alone.
                return
            if not cur.__bool__() and not (moved or not keep_entry):
                return
            var seq = self._next_seq()
            self.owner = KeyboardOwner.Hosted(next, False)
            self.pending = Optional[ResponderCommand](ResponderCommand.Enter(next, dir, seq))
        else:
            var cur = self.owner_hosted_view()
            if cur.__bool__():
                _ = self._next_seq()
                self.owner = KeyboardOwner.Rune()
                self.pending = Optional[ResponderCommand](
                    ResponderCommand.Reclaim(cur)
                )

    def on_entered(mut self, view: NativeViewId, seq: UInt64) -> Bool:
        """Applies `Entered`. Returns True when confirmation flipped to confirmed."""
        if seq != self.seq:
            return False
        var cur = self.owner_hosted_view()
        if cur.__bool__() and cur.value() == view and not self.owner_confirmed():
            self.owner = KeyboardOwner.Hosted(view, True)
            return True
        return False

    def on_refused(mut self, view: NativeViewId, seq: UInt64) -> Bool:
        """Applies `Refused`. Returns True when the pending handoff rolled back to Rune."""
        if seq != self.seq:
            return False
        var cur = self.owner_hosted_view()
        if cur.__bool__() and cur.value() == view:
            self.owner = KeyboardOwner.Rune()
            return True
        return False

    def on_clicked_in(mut self, view: NativeViewId):
        """Records an accepted direct click-in into `view`, invalidating any stale command."""
        _ = self._next_seq()
        self.owner = KeyboardOwner.Hosted(view, True)
        self.pending = Optional[ResponderCommand](None)

    def accepts_tab_out(self, view: NativeViewId, focused_view: Optional[NativeViewId]) -> Bool:
        """Whether a `TabbedOut` exit from `view` is still current."""
        var cur = self.owner_hosted_view()
        if cur.__bool__() and cur.value() == view:
            return True
        return focused_view.__bool__() and focused_view.value() == view

    def request_wrap_self(mut self, view: NativeViewId, dir: FocusDir):
        """Re-enters `view` from its start or end when it is the sole Tab stop."""
        var seq = self._next_seq()
        self.owner = KeyboardOwner.Hosted(view, False)
        self.pending = Optional[ResponderCommand](ResponderCommand.Enter(view, dir, seq))

    def request_reclaim(mut self, view: Optional[NativeViewId]):
        """Requests reclaiming platform first responder back to Rune's main content view."""
        _ = self._next_seq()
        self.owner = KeyboardOwner.Rune()
        self.pending = Optional[ResponderCommand](ResponderCommand.Reclaim(view))


struct FocusInbox(Copyable, Movable):
    """Per-window inbox of `PlatformFocusEvent`s from AppKit or UIKit callbacks, drained in FIFO
    order. Upstream also calls a host wake callback on each push; here `push` sets `wake_pending`
    and the host polls `take_wake`.
    """

    var events: List[PlatformFocusEvent]
    var wake_pending: Bool

    def __init__(out self):
        self.events = List[PlatformFocusEvent]()
        self.wake_pending = False

    def push(mut self, event: PlatformFocusEvent):
        """Appends `event` and marks a wake as pending."""
        self.events.append(event)
        self.wake_pending = True

    def is_empty(self) -> Bool:
        return len(self.events) == 0

    def take_wake(mut self) -> Bool:
        """Returns whether a push happened since the last call, and clears the flag."""
        var was = self.wake_pending
        self.wake_pending = False
        return was

    def take_all(mut self) -> List[PlatformFocusEvent]:
        """Drains all queued events in FIFO order, leaving the inbox empty."""
        var taken = self.events.copy()
        self.events = List[PlatformFocusEvent]()
        return taken^


struct NativeViewWeak(Copyable, ImplicitlyCopyable, Equatable):
    """Explicit weak handle to a hosted slot: the `NativeViewId` and whether the slot is still alive.

    Stands in for upstream's `Weak<dyn Any>`. `upgrade` answers only while the host marks the slot
    live, so a draw record never keeps a dropped `NativeView` reachable.
    """

    var view: NativeViewId
    var live: Bool

    def __init__(out self, view: NativeViewId, live: Bool):
        self.view = view
        self.live = live

    def upgrade(self) -> Optional[NativeViewId]:
        if self.live:
            return Optional[NativeViewId](self.view)
        return Optional[NativeViewId](None)

    def __eq__(self, other: Self) -> Bool:
        return self.view == other.view and self.live == other.live

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)


struct NativeViewDraw[O: Copyable & Deinitable](Movable):
    """One visible `native_view` element as built this frame, in physical pixels (upstream
    `NativeViewDraw<O>`). Elements omitted upstream (unmounted, zero-sized, dimmed out, fully clipped)
    never reach this struct.
    """

    var id: NodeId
    """The element's identity, stable across frames while it stays mounted."""
    var view_id: NativeViewId
    """The hosted slot's unique identity."""
    var rect: SIMD[DType.float32, 4]
    """Full unclipped frame `[x, y, width, height]` from the window's top left, in physical pixels."""
    var clip: Optional[SIMD[DType.float32, 4]]
    """Visible rectangular clip, or None when wholly visible."""
    var rounded_clip: Optional[NativeViewRoundedClip]
    """Nearest enclosing rounded clip, or None when none applies."""
    var radius: Float32
    """Corner radius in physical pixels, clamped to half the shorter side of `rect`."""
    var continuous: Bool
    """Continuous corners (`El::continuous_corners`)."""
    var opacity: Float32
    """Effective opacity in `0.0..=1.0`, ancestors included."""
    var placement: NativeViewPlacement
    var inert: Bool
    """Inside an inert subtree or behind a modal when hosted under the canvas."""
    var ignores_invert_colors: Bool
    var occluders: List[Self.O]
    """Visible Rune surfaces painted above this view, back to front, in physical pixels."""
    var weak: NativeViewWeak
    var punch_at: Optional[Int]
    """Start index of the `DstOut` hole punch emitted for a root-pass `Under` draw."""

    def __init__(
        out self,
        id: NodeId,
        view_id: NativeViewId,
        rect: SIMD[DType.float32, 4],
        clip: Optional[SIMD[DType.float32, 4]],
        radius: Float32,
        continuous: Bool,
        opacity: Float32,
        placement: NativeViewPlacement,
        inert: Bool,
        ignores_invert_colors: Bool,
        var occluders: List[Self.O],
        weak: NativeViewWeak,
        punch_at: Optional[Int],
    ):
        self.id = id
        self.view_id = view_id
        self.rect = rect
        self.clip = clip
        self.rounded_clip = None
        self.radius = radius
        self.continuous = continuous
        self.opacity = opacity
        self.placement = placement
        self.inert = inert
        self.ignores_invert_colors = ignores_invert_colors
        self.occluders = occluders^
        self.weak = weak
        self.punch_at = punch_at

    def with_rounded_clip(var self, rounded_clip: Optional[NativeViewRoundedClip]) -> Self:
        """Attaches an optional enclosing rounded clip to this draw record."""
        self.rounded_clip = rounded_clip
        return self^

    def points(self, scale: Float32) -> Tuple[SIMD[DType.float64, 4], Optional[SIMD[DType.float64, 4]], Float64]:
        """The full frame, optional visible clip and corner radius in window points at backing `scale`."""
        var s = Float64(max(scale, Float32(1e-3)))
        var r = SIMD[DType.float64, 4](
            Float64(self.rect[0]) / s,
            Float64(self.rect[1]) / s,
            Float64(self.rect[2]) / s,
            Float64(self.rect[3]) / s,
        )
        var c = Optional[SIMD[DType.float64, 4]](None)
        if self.clip:
            var k = self.clip.value()
            c = Optional[SIMD[DType.float64, 4]](
                SIMD[DType.float64, 4](Float64(k[0]) / s, Float64(k[1]) / s, Float64(k[2]) / s, Float64(k[3]) / s)
            )
        return (r, c, Float64(self.radius) / s)
