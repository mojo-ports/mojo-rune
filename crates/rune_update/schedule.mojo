# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/schedule.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Automatic update-check cadence and staging backoff state machines.

Deviations:
- `Instant` and `Duration` are `Int` nanoseconds from `rune_core.pacing_time` (same as the pacing
  state machines). Durations are built with `from_secs`.
- `ready_refresh_interval` takes `is_dev: Bool` instead of `BuildChannel`: `BuildChannel` lives in
  `model.rs`, which is not ported yet (step 148.1). Dev gets the 6 h cooldown and every other
  channel gets the 1 h cooldown, which is the only split the state machine uses.
- Rust enums are structs with a kind code (`AUTO_ACTIVE`, `AUTO_READY_COOLDOWN`,
  `AUTO_DEFERRED`), and events are one struct with a kind code (`EVENT_*`).
- `Option<&str>` / `Option<Instant>` returns are `Optional`.
"""
from rune_core.pacing_time import from_secs, saturating_duration_since


comptime ACTIVE_GRACE = from_secs(30 * 60)
"""How long the app may stay unfocused before due background ticks defer (30 min)."""
comptime READY_REFRESH_DEV = from_secs(6 * 60 * 60)
"""Staged-update refresh cooldown on `dev` (6 hours)."""
comptime READY_REFRESH_RELEASE = from_secs(60 * 60)
"""Staged-update refresh cooldown on every other channel (1 hour)."""
comptime BACKOFF_FIRST = from_secs(60 * 60)
"""First automatic staging failure backoff (1 hour)."""
comptime BACKOFF_SECOND = from_secs(4 * 60 * 60)
"""Second automatic staging failure backoff (4 hours)."""


def ready_refresh_interval(is_dev: Bool) -> Int:
    """Background ready-refresh cooldown: dev gets 6 h, all other channels get 1 h."""
    if is_dev:
        return READY_REFRESH_DEV
    return READY_REFRESH_RELEASE


@fieldwise_init
struct FocusWindow(Copyable, ImplicitlyCopyable):
    """Whether the host app holds OS focus, or when it lost focus (`since`, when unfocused)."""

    var focused: Bool
    var since: Int

    def is_inactive(self, now: Int) -> Bool:
        return not self.focused and saturating_duration_since(now, self.since) >= ACTIVE_GRACE

    def with_focus(self, focused: Bool, now: Int) -> FocusWindow:
        if focused:
            return FocusWindow(True, 0)
        if self.focused:
            return FocusWindow(False, now)
        return FocusWindow(False, self.since)

    def same(self, other: FocusWindow) -> Bool:
        return self.focused == other.focused and self.since == other.since


comptime AUTO_ACTIVE = 0
comptime AUTO_READY_COOLDOWN = 1
comptime AUTO_DEFERRED = 2

comptime EVENT_TICK = 0
comptime EVENT_FOCUS_CHANGED = 1
comptime EVENT_ENTERED_READY = 2
comptime EVENT_LEFT_READY = 3

comptime EFFECT_NONE = 0
comptime EFFECT_CHECK_NOW = 1


@fieldwise_init
struct AutoCheckEvent(Copyable, ImplicitlyCopyable):
    """One of Tick, FocusChanged, EnteredReady or LeftReady. Unused fields are zero."""

    var kind: Int
    var now: Int
    var ready_refresh: Int
    var focused: Bool


def tick_event(now: Int, ready_refresh: Int) -> AutoCheckEvent:
    return AutoCheckEvent(EVENT_TICK, now, ready_refresh, False)


def focus_event(focused: Bool, now: Int) -> AutoCheckEvent:
    return AutoCheckEvent(EVENT_FOCUS_CHANGED, now, 0, focused)


def entered_ready_event(now: Int) -> AutoCheckEvent:
    return AutoCheckEvent(EVENT_ENTERED_READY, now, 0, False)


def left_ready_event() -> AutoCheckEvent:
    return AutoCheckEvent(EVENT_LEFT_READY, 0, 0, False)


struct AutoCheckState(Copyable, ImplicitlyCopyable):
    """Explicit state machine governing scheduled automatic update checks.

    `kind` is `AUTO_ACTIVE`, `AUTO_READY_COOLDOWN` or `AUTO_DEFERRED`. `focus` is used by the
    first two kinds; `staged_at` only by `AUTO_READY_COOLDOWN`.
    """

    var kind: Int
    var focus: FocusWindow
    var staged_at: Int

    def __init__(out self):
        """Default state: Active and focused."""
        self.kind = AUTO_ACTIVE
        self.focus = FocusWindow(True, 0)
        self.staged_at = 0

    def same(self, other: AutoCheckState) -> Bool:
        """Field-wise equality (`PartialEq` upstream)."""
        if self.kind != other.kind:
            return False
        if self.kind == AUTO_DEFERRED:
            return True
        if self.kind == AUTO_READY_COOLDOWN and self.staged_at != other.staged_at:
            return False
        return self.focus.same(other.focus)

    def needs_focus_update(self, focused: Bool) -> Bool:
        """Fast predicate: false only when `focused` cannot change this state."""
        if self.kind == AUTO_DEFERRED:
            return focused
        return self.focus.focused != focused

    def step(mut self, event: AutoCheckEvent) -> Int:
        if event.kind == EVENT_FOCUS_CHANGED:
            if self.kind == AUTO_DEFERRED:
                if event.focused:
                    self.kind = AUTO_ACTIVE
                    self.focus = FocusWindow(True, 0)
                    return EFFECT_CHECK_NOW
                return EFFECT_NONE
            self.focus = self.focus.with_focus(event.focused, event.now)
            return EFFECT_NONE

        if event.kind == EVENT_ENTERED_READY:
            if self.kind == AUTO_DEFERRED:
                self.kind = AUTO_READY_COOLDOWN
                self.staged_at = event.now
                self.focus = FocusWindow(False, event.now)
                return EFFECT_NONE
            self.kind = AUTO_READY_COOLDOWN
            self.staged_at = event.now
            return EFFECT_NONE

        if event.kind == EVENT_LEFT_READY:
            if self.kind == AUTO_READY_COOLDOWN:
                self.kind = AUTO_ACTIVE
            return EFFECT_NONE

        # Tick
        if self.kind == AUTO_ACTIVE:
            if self.focus.is_inactive(event.now):
                self.kind = AUTO_DEFERRED
                return EFFECT_NONE
            return EFFECT_CHECK_NOW
        if self.kind == AUTO_READY_COOLDOWN:
            if saturating_duration_since(event.now, self.staged_at) < event.ready_refresh:
                return EFFECT_NONE
            if self.focus.is_inactive(event.now):
                self.kind = AUTO_DEFERRED
                return EFFECT_NONE
            # Advance staged_at so a still-current release waits another full cooldown.
            self.staged_at = event.now
            return EFFECT_CHECK_NOW
        return EFFECT_NONE


struct StageBackoff(Copyable, ImplicitlyCopyable):
    """Backoff for repeated automatic staging failures of one release version (1 h, 4 h, stop).

    A newer version or `reset()` clears it. `is_backoff` is False for the `Ready` variant.
    `has_retry` is False once retries are exhausted for this version.
    """

    var is_backoff: Bool
    var version: String
    var error: String
    var failures: Int
    var has_retry: Bool
    var retry_at: Int

    def __init__(out self):
        self.is_backoff = False
        self.version = String()
        self.error = String()
        self.failures = 0
        self.has_retry = False
        self.retry_at = 0

    def reset(mut self):
        self = StageBackoff()

    def record_failure(mut self, version: String, error: String, now: Int):
        var failures = 1
        if self.is_backoff and self.version == version:
            failures = self.failures + 1
        var has_retry = False
        var retry_at = 0
        if failures == 1:
            has_retry = True
            retry_at = now + BACKOFF_FIRST
        elif failures == 2:
            has_retry = True
            retry_at = now + BACKOFF_SECOND
        self.is_backoff = True
        self.version = version
        self.error = error
        self.failures = failures
        self.has_retry = has_retry
        self.retry_at = retry_at

    def blocks(self, version: String, now: Int) -> Optional[String]:
        """The stored error when `version` is still in backoff at `now`, else `None`."""
        if not self.is_backoff or self.version != version:
            return None
        if not self.has_retry or now < self.retry_at:
            return Optional[String](self.error)
        return None

    def retry_at_opt(self) -> Optional[Int]:
        if self.is_backoff and self.has_retry:
            return Optional[Int](self.retry_at)
        return None

    def failed_version(self) -> Optional[String]:
        if self.is_backoff:
            return Optional[String](self.version)
        return None
