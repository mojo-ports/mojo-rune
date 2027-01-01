# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/tx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# `Tx`: what a handler may say about the commit it causes.
#
# Partial port. Ported here: the commit and motion requests (`instant`, `animated`, `settle`,
# `motion`, `motion_curve`, `color_motion`, `follow_edge`), the live-only and local-only flags,
# wakes (`wake_after`, `wake_at`, `request_poll`), clock, scale, frame id, focus and hover reads,
# and `took` / `strip_live_only_motion`.
#
# Input value fields (`input_cause`, `key_fallback`, `press_activation`, `button`, `drag_id`,
# `drag_operations`) live in tx_input.mojo. Their readers are named `*_of` because Mojo does not
# allow a method and a field of the same name; upstream's `Tx::input_cause()` etc. map to those.
#
# Not ported (blocked on types or modules not yet in Mojo):
# - `TxCold` (cold.mojo) holds only `keyed_wakes` so far. Every other field and every method that
#   boxes it is not ported: scrolls, reveals, flights, live growth,
#   drop and clipboard requests, window chrome, menus, memo eviction, panic recovery,
#   `request_urgent_frame`, `hold_frame`, `defer_hover_enter`, `trace_event`, `trace_channel`,
#   `invalidate_region`, `retained_only`, `frame_work`, `is_clean_for_text_coalesce`, `take_cold`.
#   Ported keyed wakes: `wake_at_key`, `wake_after_key`, `cancel_wake`, `has_immediate_wake`,
#   `has_arming_wakes`. Wall-clock wakes are not ported.
# - Key, pointer and drag fields still missing: `PhysicalKeyCode`, `KeyPlatform`, `PointerMode`,
#   `PointerEvent` (in handlers/pointer.mojo, not yet wired into `Tx`), `RawPointerInput`,
#   `TextSelection`, `Instant`, `drop_point`, `press_point`.
# - `wall_time`, `unix_ms`, `is_app_dragging`, `active_app_drag`, `chain_step` (needs
#   `el::handlers::take_chain_flags`/`merge_chain_flags`), `is_hovered` (needs element-path and
#   flight helpers).
# - Upstream `wake_tests.rs`: all three tests are in tests/test_el_tx_wake.mojo. The doc-test
#   examples are owned by other parts.
# Layout: this package lives at el/tx/__init__.mojo (Mojo resolves `rune_el.el.tx` only through
# `__init__.mojo`), with WakeKey in el/tx/wake.mojo, matching upstream's el/tx.rs + el/tx/wake.rs.
"""`Tx`: the requests a handler makes about the commit its change causes."""

from rune_core.keys import Mods
from rune_motion.curve import Anim
from rune_motion.spring import Spring

from rune_el.el.tx.cold import TxCold
from rune_el.el.tx.wake import (
    KeyedWakeOp,
    MAX_DURATION_SECS,
    MAX_WAKE_SECS,
    WakeKey,
    normalize_wake_deadline,
)
from rune_el.el.tx_commit import Commit, MotionSource
from rune_el.el.tx_hover import HoverSnapshot
from rune_el.el.tx_input import (
    DragOperations,
    FileDragId,
    InputCause,
    KeyFallback,
    PointerButton,
    PressActivation,
)


comptime WAKE_CLAMP_SECS: Float64 = MAX_WAKE_SECS
"""A finite deadline past the wake range waits a year, as upstream does."""

comptime DEFAULT_SCALE: Float32 = 1.0
"""`Tx.scale()` reads this when the stored scale is unset or not usable."""


struct Tx(Copyable, Movable, Defaultable):
    """What a handler may say about the commit it causes. Built fresh per event by the runtime."""

    var key_repeat: Bool
    var key_inferred: Bool
    var key_rtl: Bool
    var key_on_focused: Bool
    var drag_repeat: Bool
    var input_waiting: Bool
    var text_focused: Bool
    var focused: Optional[String]
    var focused_path: Optional[String]
    var focused_link: Optional[String]
    var hover: Optional[HoverSnapshot]
    var commit: Commit
    var motion_source: Optional[MotionSource]
    var follow_edge: Bool
    var unprompted: Bool
    var asked_motion: Bool
    var polled_change: Bool
    var color_motion: Optional[Spring]
    var relayout: Bool
    var preserve_scroll_slack: Bool
    var window_step: Bool
    var wakes: List[Float64]
    var request_poll: Bool
    var touch_tap: Bool
    var pressing: Bool
    var mods: Mods
    var blur: Bool
    var focus_visible: Bool
    var keyboard_focus_only: Bool
    var keyboard_cues_latched: Bool
    var assistive: Bool
    var system_screen_reader: Bool
    var window_hidden: Bool
    var open_urls_natively: Bool
    var window_key: Optional[String]
    var window_maximized: Bool
    var by_keys: Bool
    var live_only: Bool
    var local_only: Bool
    var frame_id: UInt64
    var clock: Float64
    var t: Float64
    var scale: Float32
    var press_clicks: UInt32
    var double_click_interval: Float64
    var input_cause: Optional[InputCause]
    var key_fallback: Optional[KeyFallback]
    var press_activation: Optional[PressActivation]
    var button: PointerButton
    var drag_id: Optional[FileDragId]
    var drag_operations: DragOperations
    var cold: Optional[TxCold]

    def __init__(out self):
        self.key_repeat = False
        self.key_inferred = False
        self.key_rtl = False
        self.key_on_focused = False
        self.drag_repeat = False
        self.input_waiting = False
        self.text_focused = False
        self.focused = None
        self.focused_path = None
        self.focused_link = None
        self.hover = None
        self.commit = Commit()
        self.motion_source = None
        self.follow_edge = False
        self.unprompted = False
        self.asked_motion = False
        self.polled_change = False
        self.color_motion = None
        self.relayout = False
        self.preserve_scroll_slack = False
        self.window_step = False
        self.wakes = List[Float64]()
        self.request_poll = False
        self.touch_tap = False
        self.pressing = False
        self.mods = Mods()
        self.blur = False
        self.focus_visible = False
        self.keyboard_focus_only = False
        self.keyboard_cues_latched = False
        self.assistive = False
        self.system_screen_reader = False
        self.window_hidden = False
        self.open_urls_natively = False
        self.window_key = None
        self.window_maximized = False
        self.by_keys = False
        self.live_only = False
        self.local_only = False
        self.frame_id = 0
        self.clock = 0.0
        self.t = 0.0
        self.scale = 0.0
        self.press_clicks = 0
        self.double_click_interval = 0.0
        self.input_cause = None
        self.key_fallback = None
        self.press_activation = None
        self.button = PointerButton.primary()
        self.drag_id = None
        self.drag_operations = DragOperations()
        self.cold = None

    # Reads

    def key_fallback_of(self) -> Optional[KeyFallback]:
        """The pending platform fallback of the key press being handled, if any."""
        return self.key_fallback

    def input_cause_of(self) -> Optional[InputCause]:
        """The action that caused the text field's `on_input_change`; None outside that handler."""
        return self.input_cause

    def press_activation_of(self) -> Optional[PressActivation]:
        """Whether the press that started this gesture activated an inactive window."""
        return self.press_activation

    def button_of(self) -> PointerButton:
        """The mouse button driving this press or drag. Primary unless a runtime set another."""
        return self.button

    def drag_id_of(self) -> Optional[FileDragId]:
        """The file-drag session this event belongs to, if any."""
        return self.drag_id

    def drag_operations_of(self) -> DragOperations:
        """The operations the drag source allows; empty outside a drag."""
        return self.drag_operations

    def hovered(self) -> Optional[String]:
        """The key of the innermost keyed element under the pointer, as this event runs."""
        if self.hover:
            var h = self.hover.value().copy()
            if h.has_key:
                return Optional[String](h.key)
        return None

    def get_frame_id(self) -> UInt64:
        """Monotonic per-window frame identifier; 0 outside a frame."""
        return self.frame_id

    def get_clock(self) -> Float64:
        """The window's logical clock in seconds. 0 for a `Tx` no runtime made."""
        return self.clock

    def get_t(self) -> Float64:
        """The window's scaled animation time in seconds. 0.0 for a `Tx` no runtime made."""
        return self.t

    def get_scale(self) -> Float32:
        """Display scale in device pixels per point; 1.0 when unset or not finite positive."""
        if self.scale > 0.0 and self.scale < Float32.max and self.scale == self.scale:
            return self.scale
        return DEFAULT_SCALE

    # Motion and commit requests

    def instant(mut self):
        """Apply this change with no animation (direct manipulation)."""
        self.commit = self.commit.instant()

    def animated(mut self):
        """Animate this change even where the runtime would apply it at once."""
        self.commit = self.commit.animated()
        self.asked_motion = True

    def settle(mut self):
        """Apply with no animation and land every running track, re-pinning stick-to-bottom viewports."""
        self.commit = Commit(Commit.SETTLE)

    def settle_keep_scroll(mut self):
        """Apply with no animation and land running tracks, keeping scrolled-up viewports where they are."""
        self.commit = Commit(Commit.SETTLE_KEEP_SCROLL)

    def motion(mut self, spring: Spring):
        """Animate this change's layout with `spring` instead of each element's own."""
        self.motion_source = Optional[MotionSource](MotionSource(spring))

    def motion_curve(mut self, var anim: Anim):
        """Animate this change's layout on `anim` (a spring or a fixed-duration tween)."""
        self.motion_source = Optional[MotionSource](MotionSource.curve(anim^))

    def follow_edge_on(mut self):
        """Rows pinned to a stick-to-bottom viewport's bottom ride its edge through this change."""
        self.follow_edge = True

    def color_motion_spring(mut self, spring: Spring):
        """Animate this change's colours with `spring`."""
        self.color_motion = Optional[Spring](spring)

    # Live-only and local-only

    def set_live_only(mut self):
        """This handler changed only live values, so its event doesn't re-run the view or lay it out."""
        self.live_only = True

    def set_local_only(mut self):
        """This handler's changes only affect the active window."""
        self.local_only = True

    def stays_local(self) -> Bool:
        """Whether this change stays local to the active window (`live_only` or `local_only`)."""
        return self.live_only or self.local_only

    def strip_live_only_motion(mut self):
        """Clears motion and commit-mode fields on a live-only transaction so it can't alter another handler's."""
        self.commit = Commit(Commit.ANIMATE)
        self.asked_motion = False
        self.motion_source = None
        self.follow_edge = False
        self.color_motion = None

    @staticmethod
    def took(taken: Bool, mut tx: Tx) -> Bool:
        """A handler that declined its event (`taken` False) takes back `live_only` and `local_only`."""
        if not taken:
            tx.live_only = False
            tx.local_only = False
        return taken

    # Wakes and polls

    @staticmethod
    def wake_delay(due: Float64, clock: Float64) -> Optional[Float64]:
        """The wait from `clock` to `due`. None for an infinite or NaN deadline (it never wakes)."""
        if due != due or due - due != 0.0:
            return None
        # Upstream: `(due - clock).max(0.0)` (NaN becomes 0.0), then one year when the wait does not
        # fit in `Duration` (2^64 seconds).
        var wait = due - clock
        if not (wait > 0.0):
            wait = 0.0
        if not (wait < MAX_DURATION_SECS):
            wait = WAKE_CLAMP_SECS
        return Optional[Float64](wait)

    def wake_after(mut self, seconds: Float64):
        """Wake the app's poll hook after an unscaled duration in seconds."""
        self.wakes.append(seconds)

    def wake_at(mut self, due: Float64):
        """Wake the app's poll hook once the clock reaches `due` (seconds on `clock`)."""
        var wake = Tx.wake_delay(due, self.clock)
        if wake:
            self.wakes.append(wake.value())

    def request_poll_again(mut self):
        """Ask for `poll` to run again for work queued in state."""
        self.request_poll = True

    def _set_keyed_wake(mut self, key: WakeKey, var op: KeyedWakeOp):
        """Boxes `cold` on first use, then coalesces `op` under `key`."""
        if not self.cold:
            self.cold = Optional[TxCold](TxCold())
        self.cold.value().set_keyed_wake(key, op^)

    def wake_at_key(mut self, key: WakeKey, due: Float64):
        """Wake the app's poll hook once the clock reaches `due`, replacing any earlier wake under
        `key`. A non-finite deadline cancels the key. A deadline past the duration range is clamped
        to one year from `clock`."""
        var deadline = normalize_wake_deadline(due, self.clock)
        if deadline:
            self._set_keyed_wake(key, KeyedWakeOp.At(deadline.value()))
        else:
            self.cancel_wake(key)

    def wake_after_key(mut self, key: WakeKey, seconds: Float64):
        """Wake the app's poll hook after `seconds`, replacing any earlier wake under `key`."""
        self._set_keyed_wake(key, KeyedWakeOp.After(seconds))

    def cancel_wake(mut self, key: WakeKey):
        """Cancels any pending keyed wake under `key`. Cancelling an unarmed key is a no-op."""
        self._set_keyed_wake(key, KeyedWakeOp.Cancel())

    def has_immediate_wake(self, clock: Float64) -> Bool:
        """Whether this transaction requests an immediate next-frame wake at `clock`."""
        for w in self.wakes:
            if w == 0.0:
                return True
        if self.cold:
            for entry in self.cold.value().keyed_wakes:
                match entry.op:
                    case KeyedWakeOp.After(d):
                        if d == 0.0:
                            return True
                    case KeyedWakeOp.At(due):
                        if due <= clock:
                            return True
                    case KeyedWakeOp.Cancel():
                        pass
        return False

    def has_arming_wakes(self) -> Bool:
        """Whether this transaction carries at least one wake request that arms (rather than only
        cancels) a timer."""
        if len(self.wakes) > 0:
            return True
        if self.cold:
            for entry in self.cold.value().keyed_wakes:
                match entry.op:
                    case KeyedWakeOp.Cancel():
                        pass
                    case _:
                        return True
        return False
