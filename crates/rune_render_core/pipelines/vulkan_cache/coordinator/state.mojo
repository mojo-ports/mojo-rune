# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/pipelines/vulkan_cache/coordinator/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Save bookkeeping (`SaveState`) and its single-flight `SavePhase` machine.

Port notes:
- Mojo 1.3 has no threads, so Rust's `JoinHandle<()>` is modelled as a `WorkerId` (`UInt64`)
  that names the worker the caller would have joined. No thread is started or joined here;
  the spawn/join code that owns the real worker belongs to the coordinator port.
- Rust's `Option<T>` fields are `Optional[T]`. `last_hash: Option<[u8; 32]>` is
  `Optional[List[UInt8]]` (the 32-byte BLAKE3 digest).
- `usize` counters are `Int`. Generation counters are `UInt64`.
- Union payloads are positional (porting guide), so the Rust struct variants are documented in
  place and their field order is kept.
"""

comptime WorkerId = UInt64


enum SpawningWorker(Copyable, ImplicitlyCopyable):
    case Running
    case FinishedOk
    case AbortedOrFailed


union SavePhase(Copyable):
    """Single-flight save phase.

    Idle(last_worker): no save worker is active; `last_worker` keeps any just-finished worker so
    the next spawn or `shutdown_and_join` can join it cleanly.
    Spawning(release_when_idle, worker): the caller claimed the single-flight slot and is joining
    any prior worker or spawning the next. No prev_worker is stored here.
    Running(worker, release_when_idle): a save worker is actively running (`worker` is None in
    synchronous unit tests).
    Shutdown(spawning, worker): teardown requested; no new flushes may start.
    """

    case Idle(Optional[WorkerId])
    case Spawning(Optional[UInt64], SpawningWorker)
    case Running(Optional[WorkerId], Optional[UInt64])
    case Shutdown(Bool, Optional[WorkerId])


@fieldwise_init
struct SaveState(Copyable, Movable):
    var dirty_gen: UInt64
    var flushed_gen: UInt64
    # Bumped on every borrow, external pin, dirty mark or reopen so a deferred release ticket
    # cannot drop a handle that became active again.
    var activity_gen: UInt64
    # Bumped whenever the on-disk cache file is written or deleted, so a delayed concurrent
    # reopen cannot install an older `vk-*.bin` over a newer save.
    var reopen_gen: UInt64
    # Active internal `PipelineCacheGuard` borrows currently compiling render pipelines.
    var active_borrows: Int
    # Set when `Gpu::pipeline_cache()` or `Frame::pipeline_cache()` hands out a long-lived clone;
    # prevents `give_back` from detaching the store's handle while external owners retain it.
    var pinned_external: Bool
    var last_hash: Optional[List[UInt8]]
    var phase: SavePhase
