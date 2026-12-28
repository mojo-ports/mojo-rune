# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/heap_trim/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Guarded macOS `malloc_zone_pressure_relief(NULL, 0)` at idle rest.

Deviations from Rust:
- The `COORD`, `POST_COMPILE`, `RELIEF_CALLS` and `LAST_RELIEF_NANOS` statics become the fields
  of `MacosHeapTrim`, owned by the caller (Mojo 1.3 has no safe mutable process-wide statics).
- `Mutex`, `Condvar`, `OnceLock`, `rune_core::task::spawn` and the `InFlightGuard` RAII drop are
  thread machinery and are deferred (117.8 thread rule). The admission, guard-finish and
  counter logic they wrap is ported; the spawn call sites return a `Bool` "spawn now" instead.
- `crate::time::now()` and `Duration` are `Int` nanoseconds. The elapsed-time measurement in
  `run_pressure_relief` is deferred until a clock port exists; `last_relief_nanos` is set by
  `record_relief`.
- `trim_enabled()` reads the flag and `RUNE_MALLOC_TRIM`; the caller passes both
  (see `TrimFlags` in mod.mojo and `env_malloc_trim`).
"""

from std.ffi import external_call
from std.os import getenv
from rune_host.window.state.heap_trim.mod import (
    MACOS_QUIET_MIN_GAP_NS,
    MacosCoordinatorState,
    PostCompileTrim,
    TrimFlags,
    quiet_window_elapsed,
    trim_enabled,
)


def env_malloc_trim() -> String:
    """`RUNE_MALLOC_TRIM` value. Unset and empty both read as "" and leave trimming allowed."""
    return getenv("RUNE_MALLOC_TRIM")


def malloc_zone_pressure_relief_ffi() -> Int:
    """Calls macOS `malloc_zone_pressure_relief(NULL, 0)`: relieves every registered malloc zone,
    scavenging unused magazine pages without touching live allocations. Returns bytes relieved."""
    return Int(external_call["malloc_zone_pressure_relief", Int, Int, Int](0, 0))


struct MacosHeapTrim(Copyable, ImplicitlyCopyable, Defaultable):
    """Owned replacement for the `COORD`, `POST_COMPILE` and relief-counter statics."""

    var coord: MacosCoordinatorState
    var last_active: Optional[Int]
    var post_compile: PostCompileTrim
    var relief_calls: Int
    var last_relief_nanos: Int

    def __init__(out self):
        self.coord = MacosCoordinatorState()
        self.last_active = None
        self.post_compile = PostCompileTrim()
        self.relief_calls = 0
        self.last_relief_nanos = 0

    def note_active_frame(mut self, now: Int):
        """Records active-frame rendering on any window so an overlay hide or single-window focus
        change skips process-wide relief while another window is animating. Keeps the latest."""
        if not self.last_active or now > self.last_active.value():
            self.last_active = Optional[Int](now)

    def admit_relief(mut self, flags: TrimFlags, env_value: String, task_post_compile: Bool, enforce_quiet: Bool, now: Int) -> Bool:
        """The admission part of `spawn_relief`, minus the spawn. True means the caller should
        spawn the relief task now, which then calls `run_pressure_relief` and `finish_relief`.
        The spawn call is deferred (thread rule)."""
        if not trim_enabled(flags.trim_enabled, Optional[String](env_value)):
            return False
        if enforce_quiet:
            if not quiet_window_elapsed(now, self.last_active, MACOS_QUIET_MIN_GAP_NS):
                return False
        if task_post_compile:
            if not self.post_compile.try_start():
                return False
        var admitted = self.coord.try_admit(task_post_compile, now)
        if not admitted:
            if task_post_compile:
                self.post_compile.finish(False)
            return False
        return True

    def maybe_trim_heap_post_compile(mut self, flags: TrimFlags, env_value: String, now: Int) -> Bool:
        """Startup relief (no quiet-window check). True means spawn `malloc-relief-startup` now."""
        return self.admit_relief(flags, env_value, True, False, now)

    def maybe_trim_heap(mut self, flags: TrimFlags, env_value: String, now: Int) -> Bool:
        """Idle-rest relief (enforces the quiet window). True means spawn `malloc-relief` now."""
        return self.admit_relief(flags, env_value, False, True, now)

    def finish_relief(mut self, post_compile: Bool, completed: Bool, now: Int):
        """Body of `InFlightGuard::drop`: finishes the coordinator, then the post-compile slot.
        The worker calls this from its RAII guard, which is deferred with the spawn."""
        self.coord.finish(post_compile, now)
        if post_compile:
            self.post_compile.finish(completed)

    def record_relief(mut self, elapsed_nanos: Int):
        """Stores the timing of one relief call and bumps the call count."""
        self.last_relief_nanos = elapsed_nanos
        self.relief_calls += 1

    def run_pressure_relief(mut self):
        """Worker body: one `malloc_zone_pressure_relief(NULL, 0)` call. The elapsed time is 0
        until the clock port lands; see the module doc."""
        _ = malloc_zone_pressure_relief_ffi()
        self.record_relief(0)

    def is_busy(self) -> Bool:
        return self.coord.is_busy()

    def reset_cooldown_for_test(mut self):
        if not self.coord.trim.running:
            self.coord.trim.last_done = None
        self.last_active = None

    def reset_post_compile_for_test(mut self):
        self.post_compile = PostCompileTrim()

    # Deferred (thread rule): `wait_idle` blocks on `Condvar::wait` until `is_busy()` is False.
    # Callers poll `is_busy()` until the Condvar port lands.
