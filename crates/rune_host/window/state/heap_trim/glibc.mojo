# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/heap_trim/glibc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve glibc allocator symbols and run guarded trims on the shared task pool.

Deviations from Rust:
- The `GLIBC_TRIM`, `GLIBC_C_TRIM`, `COORD`, `POST_COMPILE`, `TRIM_CALLS` and `LAST_TRIM_NANOS`
  statics become the fields of `GlibcHeapTrim`, owned by the caller.
- `dlsym(RTLD_DEFAULT, ...)` and the typed `malloc_trim` / `mallinfo2` calls are deferred: Mojo
  1.3 has no dynamic typed call through a `dlsym` pointer in this port yet. The resolved trim
  function is passed in as `have_trim_fn: Bool` (the handle is a `ProbeCache` `Int`). glibc is
  absent on macOS, where this module is compiled but never used.
- The real libc probe host (`malloc`/`free`, `mallinfo2`) is deferred with the same FFI work.
- `Mutex`, `Condvar`, `OnceLock`, `rune_core::task::spawn`, the thread sleep and yield in the
  probe retry, and `wait_idle` are deferred (117.8 thread rule). The admission, step and
  counter logic they wrap is ported; spawn call sites return a `Bool` "spawn now".
- `crate::time::now()` is `Int` nanoseconds. The elapsed time is passed in by the caller until
  the clock port lands.
"""

from rune_host.window.state.heap_trim.mod import (
    PostCompileTrim,
    TrimEffect,
    TrimEvent,
    TrimFlags,
    TrimState,
    step,
    trim_enabled,
)
from rune_host.window.state.heap_trim.probe import ProbeCache
from std.os import getenv


# Large fallback probe size strictly above glibc's `DEFAULT_MMAP_THRESHOLD_MAX` (32 MiB on 64-bit):
# glibc serves it via `mmap` directly without raising `mp_.mmap_threshold`.
comptime PROBE_MMAP_SIZE_64: Int = 64 * 1024 * 1024
# Last-resort fallback used only when `PROBE_MMAP_SIZE_64` returns null. 0 means None (32-bit).
comptime PROBE_LOW_MEM_FALLBACK_SIZE_64: Int = 4 * 1024 * 1024
# Attempt index after which noisy retries sleep 1 ms so transient parallel bursts drain.
comptime PROBE_SLEEP_AFTER: Int = 4


struct GlibcHeapTrim(Copyable, ImplicitlyCopyable, Defaultable):
    """Owned replacement for the glibc module statics."""

    var trim: TrimState
    var post_compile: PostCompileTrim
    var probe: ProbeCache
    var trim_calls: Int
    var last_trim_nanos: Int

    def __init__(out self):
        self.trim = TrimState()
        self.post_compile = PostCompileTrim()
        self.probe = ProbeCache()
        self.trim_calls = 0
        self.last_trim_nanos = 0

    def maybe_trim_heap_post_compile(mut self, flags: TrimFlags) -> Bool:
        """Startup trim (no cooldown). True means spawn `malloc-trim-startup` now. The worker then
        runs `malloc_trim(0)` if `have_trim_fn`, and calls `finish_post_compile(True)`.
        The spawn-failed branch calls `finish_post_compile(False)` instead."""
        if not trim_enabled(flags.trim_enabled, Optional[String](getenv("RUNE_MALLOC_TRIM"))):
            return False
        return self.post_compile.try_start()

    def finish_post_compile(mut self, completed: Bool):
        self.post_compile.finish(completed)

    def maybe_trim_heap(mut self, flags: TrimFlags, have_trim_fn: Bool, now: Int) -> Bool:
        """Idle-rest trim behind the `TrimState` cooldown. True means spawn `malloc-trim` now. The
        worker then calls `finish_trim(now)` after `malloc_trim(0)` and `record_trim`. The spawn
        failure branch also calls `finish_trim(now)`."""
        if not trim_enabled(flags.trim_enabled, Optional[String](getenv("RUNE_MALLOC_TRIM"))):
            return False
        if not have_trim_fn:
            return False
        var effects = step(self.trim, TrimEvent.rested(now))
        return len(effects) > 0 and effects.items[0] == TrimEffect.Trim

    def finish_trim(mut self, now: Int):
        """Worker tail (and spawn-failure branch): `TrimState` `Finished` at `now`."""
        _ = step(self.trim, TrimEvent.finished(now))

    def record_trim(mut self, elapsed_nanos: Int):
        """Stores the timing of one `malloc_trim(0)` call and bumps the call count."""
        self.last_trim_nanos = elapsed_nanos
        self.trim_calls += 1

    def reset_cooldown_for_test(mut self):
        if not self.trim.running:
            self.trim.last_done = None

    # Deferred (thread rule): `wait_idle` blocks on `Condvar` until `trim.running` is False.
    # Callers poll `trim.running` until the Condvar port lands.
    # Deferred (FFI): `uses_glibc_allocator`, `active_trim_fn` and `resolve_glibc_trim` need
    # dynamic `dlsym` plus typed `malloc_trim` / `mallinfo2` calls. `have_trim_fn` is their result.
