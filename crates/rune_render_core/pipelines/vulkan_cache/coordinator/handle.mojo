# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/pipelines/vulkan_cache/coordinator/handle.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure `CacheHandleState` transition function and its event / effect unions.

Port notes:
- Rust's generic `T` (instantiated with `wgpu::PipelineCache` at runtime) becomes a Mojo type
  parameter. Only moves and copies of `T` happen here, so the port needs no Vulkan adapter.
- Rust's `T: Clone` becomes `ImplicitlyCopyable`, the Mojo 1.3 bound for cheap copies.
- Struct-like variants (`InstallReopened { handle, stale }`, `Use { handle, discard }`) are positional
  payloads, as the porting guide requires for unions.
- Rust `PartialEq`/`Eq`/`Debug` derives are not ported (not used by the transitions).
- `step_cache_handle` takes `mut state`; the Rust `&mut` slot is the same object.
"""

comptime _Handle = ImplicitlyCopyable & Deinitable


union CacheHandleState[T: _Handle](Copyable):
    """Explicit lifecycle state of a per-device `wgpu::PipelineCache` handle."""

    case Open(Self.T)
    case Released()


union CacheHandleEvent[T: _Handle](Copyable):
    """Input events for `step_cache_handle`."""

    case Acquire()
    # Caller reopened a fresh handle outside locks; `stale` is true when a newer disk save
    # completed while the caller was reopening.
    case InstallReopened(Self.T, Bool)
    # Idle rest (`give_back`) or park (`clear_for_park`); `can_release_now` is true only when
    # persistence is idle, clean and unpinned.
    case Release(Bool)
    # Background save worker drained cleanly with a verified deferred-release ticket.
    case SaveDrained()


union CacheHandleEffect[T: _Handle](Copyable):
    """Effects returned by `step_cache_handle`, executed by the caller outside any mutex."""

    # Handle is open; caller uses `handle` and drops `discard` (if a race lost) outside the lock.
    case Use(Self.T, Optional[Self.T])
    # Handle is released; caller loads `vk-*.bin`, creates the pipeline cache outside locks,
    # then feeds `CacheHandleEvent.InstallReopened`.
    case Reopen()
    # Reopened handle was loaded against an older `reopen_gen`; drop `discard` and re-read.
    case RetryReopen(Self.T)
    # Handle transitioned Open -> Released; caller MUST drop `T` outside the mutex.
    case DropOutsideLock(Self.T)
    # Handle stays Open while pending or in-flight persistence completes.
    case DeferReleaseUntilSaved()
    # Already Released; nothing to do.
    case Noop()


def step_cache_handle[T: _Handle](mut state: CacheHandleState[T], var event: CacheHandleEvent[T]) -> CacheHandleEffect[T]:
    """Pure transition function for `CacheHandleState`. Matches on a snapshot so `state` can be
    reassigned inside a branch (the Rust `&mut` slot)."""
    var snapshot = state.copy()
    match event:
        case CacheHandleEvent[T].Acquire():
            match snapshot:
                case CacheHandleState[T].Open(handle):
                    return CacheHandleEffect[T].Use(handle, None)
                case CacheHandleState[T].Released():
                    return CacheHandleEffect[T].Reopen()
        case CacheHandleEvent[T].InstallReopened(fresh, stale):
            match snapshot:
                case CacheHandleState[T].Released():
                    if stale:
                        return CacheHandleEffect[T].RetryReopen(fresh)
                    state = CacheHandleState[T].Open(fresh)
                    return CacheHandleEffect[T].Use(fresh, None)
                case CacheHandleState[T].Open(existing):
                    return CacheHandleEffect[T].Use(existing, Optional[T](fresh))
        case CacheHandleEvent[T].Release(can_release_now):
            match snapshot:
                case CacheHandleState[T].Open(handle):
                    if can_release_now:
                        state = CacheHandleState[T].Released()
                        return CacheHandleEffect[T].DropOutsideLock(handle)
                    return CacheHandleEffect[T].DeferReleaseUntilSaved()
                case CacheHandleState[T].Released():
                    return CacheHandleEffect[T].Noop()
        case CacheHandleEvent[T].SaveDrained():
            match snapshot:
                case CacheHandleState[T].Open(handle):
                    state = CacheHandleState[T].Released()
                    return CacheHandleEffect[T].DropOutsideLock(handle)
                case CacheHandleState[T].Released():
                    return CacheHandleEffect[T].Noop()
