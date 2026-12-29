# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/split/prefetch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Background prefetch queue and public prefetch / chunk-state queries (step 129.64).

`IdlePrefetchQueue` and `should_skip_idle_prefetch` are pure, so deduplication, active and loaded
skipping, and Save-Data and slow-connection gating are tested deterministically.

Deviations (Mojo 1.3 has no mutable globals, and the port is single-threaded):
- The process-wide idle policy (`IDLE_PREFETCH_POLICY`) is an `IdlePrefetchSettings` value that the
  owner passes in. `prefetch_idle_with` takes the policy explicitly.
- Upstream's browser paths (`super::web`: manifest, idle timers, JS bridge) are not ported. On native
  targets upstream is already a no-op, and the port keeps those native results: prefetch calls do
  nothing, `manifest_chunks` is empty, and `chunk_state` reports any non-empty name as loaded.
"""

from std.collections import Dict
from rune_core.strutil import eq_ignore_ascii_case, trim
from rune.split.loader import ChunkState, SplitLoader


comptime POLICY_RESPECT_SAVE_DATA: Int8 = 0
comptime POLICY_ALWAYS: Int8 = 1


struct IdlePrefetchPolicy(Copyable, ImplicitlyCopyable, Equatable):
    """Whether background idle prefetching respects `saveData` and slow `effectiveType` hints.

    Explicit prefetch calls always run regardless of this policy.
    """

    var kind: Int8

    def __init__(out self, kind: Int8):
        self.kind = kind

    @staticmethod
    def respect_save_data() -> IdlePrefetchPolicy:
        """Skip background idle prefetching on Save-Data or a 2g connection. The default."""
        return IdlePrefetchPolicy(POLICY_RESPECT_SAVE_DATA)

    @staticmethod
    def always() -> IdlePrefetchPolicy:
        """Always run background idle prefetching."""
        return IdlePrefetchPolicy(POLICY_ALWAYS)

    def __eq__(self, o: IdlePrefetchPolicy) -> Bool:
        return self.kind == o.kind


struct IdlePrefetchSettings(Copyable, Movable):
    """The default policy used by idle prefetch (Rust's process-wide `IDLE_PREFETCH_POLICY`)."""

    var current: IdlePrefetchPolicy

    def __init__(out self):
        self.current = IdlePrefetchPolicy.respect_save_data()

    def policy(self) -> IdlePrefetchPolicy:
        return self.current

    def set_policy(mut self, policy: IdlePrefetchPolicy):
        self.current = policy


def should_skip_idle_prefetch(policy: IdlePrefetchPolicy, save_data: Bool, effective_type: Optional[String]) -> Bool:
    """True under `RespectSaveData` when `save_data` is set, or `effective_type` (trimmed, ASCII case-insensitive)
    is "2g" or "slow-2g". Always False under `Always`."""
    if policy.kind == POLICY_ALWAYS:
        return False
    if save_data:
        return True
    if effective_type:
        var t = trim(effective_type.value().copy())
        return eq_ignore_ascii_case(t, "2g") or eq_ignore_ascii_case(t, "slow-2g")
    return False


struct PendingEntry(Copyable, Movable):
    """One queued chunk with its own policy."""

    var chunk: String
    var policy: IdlePrefetchPolicy

    def __init__(out self, var chunk: String, policy: IdlePrefetchPolicy):
        self.chunk = chunk^
        self.policy = policy


struct IdlePrefetchQueue(Movable):
    """FIFO queue of logical split chunks waiting for background idle prefetch.

    Skips empty names, and any chunk that is already loading or loaded, both when enqueued and when popped.
    """

    var pending: List[PendingEntry]
    var queued: Dict[String, Bool]

    def __init__(out self):
        self.pending = List[PendingEntry]()
        self.queued = Dict[String, Bool]()

    def is_empty(self) -> Bool:
        return len(self.pending) == 0

    def len(self) -> Int:
        return len(self.pending)

    def contains(self, chunk: String) -> Bool:
        return chunk in self.queued

    def clear(mut self):
        self.pending = List[PendingEntry]()
        self.queued = Dict[String, Bool]()

    def remove(mut self, chunk: String) -> Bool:
        """Removes `chunk` if queued, keeping the FIFO order of the rest. True iff it was removed."""
        if chunk not in self.queued:
            return False
        _ = self.queued.pop(chunk, False)
        for i in range(len(self.pending)):
            if self.pending[i].chunk == chunk:
                _ = self.pending.pop(i)
                break
        return True

    def enqueue(mut self, var chunk: String, loader: SplitLoader) -> Bool:
        return self.enqueue_with_policy(chunk^, IdlePrefetchPolicy.respect_save_data(), loader)

    def enqueue_with_policy(mut self, var chunk: String, policy: IdlePrefetchPolicy, loader: SplitLoader) -> Bool:
        """Enqueues `chunk` if it is non-empty and Unloaded in `loader`. True iff it was newly added.

        A chunk already queued keeps its FIFO slot. Its policy is promoted to `Always` only when it is
        re-enqueued with `Always`, and never downgraded.
        """
        if chunk.byte_length() == 0 or not loader.state(chunk).is_unloaded():
            return False
        if chunk in self.queued:
            if policy.kind == POLICY_ALWAYS:
                for i in range(len(self.pending)):
                    if self.pending[i].chunk == chunk:
                        self.pending[i].policy = IdlePrefetchPolicy.always()
            return False
        self.queued[chunk] = True
        self.pending.append(PendingEntry(chunk^, policy))
        return True

    def enqueue_all(mut self, chunks: List[String], loader: SplitLoader) -> Int:
        return self.enqueue_all_with_policy(chunks, IdlePrefetchPolicy.respect_save_data(), loader)

    def enqueue_all_with_policy(mut self, chunks: List[String], policy: IdlePrefetchPolicy, loader: SplitLoader) -> Int:
        var added = 0
        for chunk in chunks:
            if self.enqueue_with_policy(chunk.copy(), policy, loader):
                added += 1
        return added

    def pop_next(mut self, loader: SplitLoader) -> Optional[String]:
        var entry = self.pop_next_with_policy(loader)
        if entry:
            return Optional[String](entry.value().chunk.copy())
        return Optional[String]()

    def pop_next_with_policy(mut self, loader: SplitLoader) -> Optional[PendingEntry]:
        """The next entry whose chunk is still Unloaded. Entries that became loading or loaded are discarded."""
        while len(self.pending) > 0:
            var entry = self.pending.pop(0)
            _ = self.queued.pop(entry.chunk, False)
            if loader.state(entry.chunk).is_unloaded():
                return Optional[PendingEntry](entry^)
        return Optional[PendingEntry]()

    def pop_next_eligible(mut self, loader: SplitLoader, save_data: Bool, effective_type: Optional[String]) -> Optional[String]:
        """Like `pop_next`, but skips (and discards) entries whose own policy fails the network hints.

        Later `Always` entries still drain.
        """
        while True:
            var next = self.pop_next_with_policy(loader)
            if not next:
                return Optional[String]()
            var entry = next.value().copy()
            if not should_skip_idle_prefetch(entry.policy, save_data, effective_type):
                return Optional[String](entry.chunk.copy())


def prefetch(chunk: String):
    """Starts a background fetch for `chunk`. A no-op on native targets, where all code is linked."""
    _ = chunk


def prefetch_idle():
    """Queues the manifest chunks for idle prefetch. A no-op on native targets."""
    pass


def prefetch_idle_with_policy(chunks: List[String], policy: IdlePrefetchPolicy):
    """Queues caller-specified chunks for idle prefetch under `policy`. A no-op on native targets."""
    _ = chunks
    _ = policy


def prefetch_idle_cancel():
    """Cancels the pending idle prefetch. A no-op on native targets."""
    pass


def manifest_chunks() -> List[String]:
    """The manifest's chunk names. Empty on native targets."""
    return List[String]()


def chunk_state(chunk: String) -> ChunkState:
    """Native targets link all code, so any non-empty name is Loaded and an empty name is Unloaded."""
    if chunk.byte_length() == 0:
        return ChunkState.unloaded()
    return ChunkState.loaded()


def is_chunk_loaded(chunk: String) -> Bool:
    return chunk.byte_length() > 0
