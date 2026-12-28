# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/time.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Clocks, native branch only. `Instant` and `SystemTime` are the rune_time types (monotonic and
wall clock on macOS and Linux). The browser page clock (`page_clock`, `web_timers`) is not ported:
Mojo 1.3 has no wasm target, so the turn clock is a no-op and the page's `performance.now()` is
reported as absent. `LocalTime` (time/local.rs) is not part of this module yet.
"""
from rune_time.clock import Instant, SystemTime, UNIX_EPOCH


def now() -> Instant:
    """Current monotonic instant."""
    return Instant.now()


def system_now() raises -> SystemTime:
    """Current wall-clock instant."""
    return SystemTime.now()


@fieldwise_init
struct TurnClockGuard(Copyable, ImplicitlyCopyable):
    """Native turn clock guard: holds nothing (the browser build pins the page clock)."""

    var _unused: Bool


def enter_turn_clock() -> TurnClockGuard:
    return TurnClockGuard(False)


def refresh_turn_clock() -> Instant:
    return now()


def turn_now() -> Instant:
    return now()


def instant_page_ms(at: Instant) -> Optional[Float64]:
    """The page's `performance.now()` in ms for `at`; always None natively."""
    return None


def for_winit(at: Instant) -> Instant:
    return at
