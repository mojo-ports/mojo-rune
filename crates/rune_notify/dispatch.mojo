# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/dispatch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of dispatch.rs (step 124.3): the bounded per-id generation tracker.

Ported: `PendingGenerations` (cap, post, remove, is_current, complete, len). Each `post(id)`
mints a newer generation for `id`; a stale completion is rejected. Capacity is bounded and
evicts the oldest entry. The Rust version keeps a HashMap plus a BTreeMap; this port keeps
parallel lists ordered by sequence number (sequence numbers only grow, so list order equals
sequence order), which is enough for the bounded size (`PENDING_GENERATIONS_MAX` = 512).

Not ported (no threads, closures or Arc in this port):
- `Handler`, `handler()`, `deliver`, `caught` (closure handler behind a mutex, catch_unwind).
- `pending()`, `deliver_or_buffer` (click inbox behind a mutex; needs `ios_format`).
"""


comptime PENDING_GENERATIONS_MAX: Int = 512


struct PendingGenerations(Movable):
    """Monotonic generation per notification id, bounded by `cap`."""

    var cap: Int
    var next_seq: UInt64
    var ids: List[String]
    var seqs: List[UInt64]

    def __init__(out self, cap: Int):
        self.cap = cap
        self.next_seq = 1
        self.ids = List[String]()
        self.seqs = List[UInt64]()

    def __init__(out self):
        self.cap = PENDING_GENERATIONS_MAX
        self.next_seq = 1
        self.ids = List[String]()
        self.seqs = List[UInt64]()

    def _alloc_seq(mut self) -> UInt64:
        var seq: UInt64 = self.next_seq
        self.next_seq = seq + 1
        if self.next_seq == 0:
            self.next_seq = 1
        return seq

    def _index_of(self, id: String) -> Int:
        for i in range(len(self.ids)):
            if self.ids[i] == id:
                return i
        return -1

    def post(mut self, id: String) -> UInt64:
        """Mints a new generation for `id`, superseding an earlier in-flight post with the same
        id. Returns 0 when the capacity is zero. Evicts the oldest entry when over capacity."""
        if self.cap == 0:
            return 0
        var seq = self._alloc_seq()
        var at = self._index_of(id)
        if at >= 0:
            _ = self.ids.pop(at)
            _ = self.seqs.pop(at)
        self.ids.append(id)
        self.seqs.append(seq)
        while len(self.ids) > self.cap:
            _ = self.ids.pop(0)
            _ = self.seqs.pop(0)
        return seq

    def remove(mut self, id: String):
        """Invalidates any in-flight post for `id`, so its completion is skipped."""
        var at = self._index_of(id)
        if at >= 0:
            _ = self.ids.pop(at)
            _ = self.seqs.pop(at)

    def is_current(self, id: String, seq: UInt64) -> Bool:
        """True when `seq` is still the active in-flight generation for `id`."""
        if seq == 0:
            return False
        var at = self._index_of(id)
        return at >= 0 and self.seqs[at] == seq

    def complete(mut self, id: String, seq: UInt64) -> Bool:
        """Consumes (id, seq) if still current; True means the caller should submit."""
        if not self.is_current(id, seq):
            return False
        self.remove(id)
        return True

    def len(self) -> Int:
        return len(self.ids)
