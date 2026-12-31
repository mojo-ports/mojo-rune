# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Tracked[T]`: state a view reads that tells regions when it changed (single-threaded port).

Upstream keeps the read stack, the recording depth and the write epoch in thread-locals, and the
slot table in process statics. Mojo 1.3 has neither, so all of it lives in `TrackedState`, which
every call takes as `mut st`. Upstream's `Deref`/`DerefMut`, `Drop` and `tracked_reads(closure)`
cannot take a context, so the port uses explicit methods:

- read: `value.get(st)` (records the read), write: `value.get_mut(st)` or `set`/`touch` (bump);
- drop: `value^.release(st)` (Mojo `__del__` takes no context, so the caller releases);
- a scope: `ReadScope(st)` owns one frame and closes it on finish or drop. The `TrackedState` must
  outlive the scope because Mojo destructors cannot borrow an implicit thread-local owner.

Not ported in this part (named in State): `tracked/deps.rs` (`RecordedDep`, `dedup_deps`,
`all_deps_hold`, `check_deps_inline`, the pull-validated `Selector` edges) belongs to 57.21, so
`Reads.deps`, `record_dep`, `record_deps` and the `deps` half of `Reads.changed` are left out;
`tracked_reads` (closure) and `Paused` are replaced by explicit state calls. Idle frame pooling is
kept with a 16-frame cap and a 64-key capacity cap; Mojo `List` allocation capacities can differ
from Rust `Vec` capacities.
"""

from rune_core.tracked.slab import (
    CellKey,
    SlabState,
    DEAD,
    maybe_shrink_free,
)

# Maximum number of idle `ReadFrame`s upstream keeps once the explicit read scope unwinds.
comptime MAX_POOLED_FRAMES: Int = 16
comptime MAX_POOLED_FRAME_CAP: Int = 64


def _prepare_keys(mut keys: List[CellKey]):
    """Sorts the keys and drops duplicates (upstream `prepare_keys`)."""
    if len(keys) <= 1:
        return
    for i in range(1, len(keys)):
        var j = i
        while j > 0 and keys[j] < keys[j - 1]:
            var tmp = keys[j]
            keys[j] = keys[j - 1]
            keys[j - 1] = tmp
            j -= 1
    var out = List[CellKey]()
    for k in keys:
        if len(out) == 0 or out[len(out) - 1] != k:
            out.append(k)
    keys = out^


struct ReadFrame(Movable):
    """Cells read by one building region (upstream `ReadFrame`, keys only)."""

    var keys: List[CellKey]

    def __init__(out self):
        self.keys = List[CellKey]()


def _clear_retained(mut frame: ReadFrame):
    frame.keys.clear()
    if frame.keys.capacity() > MAX_POOLED_FRAME_CAP:
        frame.keys = List[CellKey]()


struct Reads(Movable):
    """The `Tracked` cells a closure read, at the versions it observed (upstream `Reads`)."""

    var keys: List[Tuple[CellKey, UInt64]]

    def __init__(out self):
        self.keys = List[Tuple[CellKey, UInt64]]()

    def len(self) -> Int:
        return len(self.keys)

    def keys_changed(self, st: TrackedState) -> Bool:
        """Whether a recorded cell was written or dropped since."""
        for entry in self.keys:
            if not st.slab.entry_holds(entry[0], entry[1]):
                return True
        return False

    def all_verified_at(self) -> Bool:
        """Whether every recorded key is live (no dead snapshot, odd generation)."""
        for entry in self.keys:
            if (entry[1] & DEAD) != 0 or (entry[0].generation & 1) == 0:
                return False
        return True

    def changed(self, st: TrackedState) -> Bool:
        """Whether any value read was written or dropped since (deps not ported, see module)."""
        return self.keys_changed(st)

    def read(self, mut st: TrackedState):
        """Counts the cells as read again inside a region that is building."""
        if st.is_recording() and len(self.keys) > 0 and st.depth > 0:
            var idx = st.depth - 1
            for entry in self.keys:
                st.frames[idx].keys.append(entry[0])


struct TrackedState(Movable):
    """Thread-local state of upstream `tracked` made explicit: slab, epoch, recording, reads."""

    var slab: SlabState
    var write_epoch: UInt64
    var recording: UInt32
    var frames: List[ReadFrame]
    var depth: Int

    def __init__(out self):
        self.slab = SlabState()
        self.write_epoch = 1
        self.recording = 0
        self.frames = List[ReadFrame]()
        self.depth = 0

    def bump_epoch(mut self):
        """Local selector invalidation: `0` is reserved as "never verified"."""
        var e = self.write_epoch + 1
        if e == 0:
            e = 1
        self.write_epoch = e

    def current_epoch(self) -> Tuple[UInt64, UInt64]:
        """(local selector epoch, global tracked epoch)."""
        return (self.write_epoch, self.slab.global_epoch)

    def is_recording(self) -> Bool:
        return self.recording > 0

    def pause(mut self) -> UInt32:
        """Suppresses raw reads; returns what `resume` restores."""
        var prev = self.recording
        self.recording = 0
        return prev

    def resume(mut self, recording: UInt32):
        self.recording = recording

    def begin(mut self):
        """A region starts building: its reads go to a frame of their own."""
        self.recording += 1
        if self.depth == len(self.frames):
            self.frames.append(ReadFrame())
        self.depth += 1

    def record_key(mut self, key: CellKey):
        """Records a read of `key` in the innermost building frame."""
        if self.recording > 0 and self.depth > 0:
            var idx = self.depth - 1
            var n = len(self.frames[idx].keys)
            if n == 0 or self.frames[idx].keys[n - 1] != key:
                self.frames[idx].keys.append(key)

    def _pop(mut self) -> Int:
        """Ends the innermost frame; returns its index, or -1 when none is open."""
        if self.recording > 0:
            self.recording -= 1
        if self.depth == 0:
            return -1
        self.depth -= 1
        return self.depth

    def _maybe_truncate_idle(mut self):
        if self.depth == 0 and len(self.frames) > MAX_POOLED_FRAMES:
            self.frames = List[ReadFrame]()
            for _ in range(MAX_POOLED_FRAMES):
                self.frames.append(ReadFrame())

    def shrink_read_frames(mut self):
        """Drops all idle frames, or keeps only active frames with tightly rebuilt buffers."""
        if self.depth == 0:
            self.frames = List[ReadFrame]()
            return
        var active = List[ReadFrame]()
        for i in range(self.depth):
            var frame = ReadFrame()
            for key in self.frames[i].keys:
                frame.keys.append(key)
            active.append(frame^)
        self.frames = active^

    def end_generational(mut self) -> List[Tuple[UInt64, UInt64]]:
        """The region that `begin` started finished: (packed key, snapshot version) per cell."""
        var out = List[Tuple[UInt64, UInt64]]()
        var idx = self._pop()
        if idx < 0:
            return out^
        var keys = self.frames[idx].keys.copy()
        _prepare_keys(keys)
        for k in keys:
            out.append((k.pack(), self.slab.snapshot_version(k)))
        _clear_retained(self.frames[idx])
        self._maybe_truncate_idle()
        return out^

    def end_frame_into(mut self, mut out: Reads):
        """Like `end_generational`, but into a `Reads` (keys with versions)."""
        out.keys.clear()
        var idx = self._pop()
        if idx < 0:
            return
        var keys = self.frames[idx].keys.copy()
        _prepare_keys(keys)
        for k in keys:
            out.keys.append((k, self.slab.snapshot_version(k)))
        _clear_retained(self.frames[idx])
        self._maybe_truncate_idle()


struct ReadScope(Movable):
    """RAII read frame bound to one explicit `TrackedState` owner."""

    var state: Pointer[TrackedState, MutUntrackedOrigin]
    var active: Bool

    def __init__(out self, mut state: TrackedState):
        state.begin()
        self.state = Pointer[TrackedState, MutUntrackedOrigin](
            unsafe_from_address=Int(Pointer(to=state))
        )
        self.active = True

    def finish_into(mut self, mut reads: Reads):
        if self.active:
            self.state[].end_frame_into(reads)
            self.active = False

    def finish(mut self) -> Reads:
        var reads = Reads()
        self.finish_into(reads)
        return reads^

    def discard(mut self):
        var reads = Reads()
        self.finish_into(reads)

    def __deinit__(deinit self):
        if self.active:
            var discarded = Reads()
            self.state[].end_frame_into(discarded)


struct TrackedToken(Copyable, ImplicitlyCopyable):
    """A `Copy` read handle to an existing `Tracked` cell (no ownership, no new cell)."""

    var id: UInt64
    var key: CellKey

    def __init__(out self, id: UInt64, key: CellKey):
        self.id = id
        self.key = key

    def record(self, mut st: TrackedState):
        """Records a read of the underlying cell in the active scope, if any."""
        st.record_key(self.key)

    def get_id(self) -> UInt64:
        """The cell's id (does not record a read)."""
        return self.id

    def version(self, st: TrackedState) -> UInt64:
        """Writes seen so far, `UInt64.MAX` once the slot is recycled (no read recorded)."""
        return st.slab.read_token_version(self.key)


struct Tracked[T: Movable & Deinitable](Movable):
    """A value whose reads and writes regions see. See the module docstring for the API."""

    var id: UInt64
    var key: CellKey
    var value: Self.T

    def __init__(out self, var value: Self.T, mut st: TrackedState):
        self.id = st.slab.alloc_id()
        self.key = st.slab.alloc_cell()
        self.value = value^

    def _bump(self, mut st: TrackedState):
        if st.slab.bump_cell(self.key):
            st.bump_epoch()

    def untracked(ref self) -> ref[self] Self.T:
        """The value without recording a read."""
        return self.value

    def clone(mut self, mut st: TrackedState) -> Tracked[Self.T] where conforms_to(Self.T, Copyable):
        """Copies the value into a fresh cell and records a read of the source cell."""
        st.record_key(self.key)
        var copied = Self.T(copy=self.value)
        return Tracked[Self.T](copied^, st)

    def get(ref self, mut st: TrackedState) -> ref[self] Self.T:
        """The value, recording a read in the active scope."""
        st.record_key(self.key)
        return self.value

    def get_mut(mut self, mut st: TrackedState) -> ref[self] Self.T:
        """The value for writing: counts as a write."""
        self._bump(st)
        return self.value

    def touch(self, mut st: TrackedState):
        """Marks the value changed without borrowing it mutably."""
        self._bump(st)

    def set(mut self, var value: Self.T, mut st: TrackedState) -> Bool where conforms_to(Self.T, Equatable):
        """Replaces the value when it differs (equality without recording reads)."""
        var rec = st.pause()
        var same = self.value == value
        st.resume(rec)
        if same:
            return False
        self.value = value^
        self._bump(st)
        return True

    def get_id(self) -> UInt64:
        return self.id

    def version(self, st: TrackedState) -> UInt64:
        """Writes seen so far across the cell's life (read without recording)."""
        return st.slab.read_live_version(self.key)

    def token(self) -> TrackedToken:
        return TrackedToken(self.id, self.key)

    def release(var self, mut st: TrackedState):
        """Drops the value: its cell is retired or recycled (upstream `Drop`)."""
        if st.slab.free_cell(self.key):
            st.bump_epoch()


def shrink_tracked_slab(mut st: TrackedState):
    """Shrinks the free-slot pool and resets or compacts the explicit read-frame pool."""
    st.slab.shrink_tracked_slab()
    st.shrink_read_frames()


def tracked_slab_bytes(st: TrackedState) -> Int:
    return st.slab.tracked_slab_bytes()


def key_holds(st: TrackedState, key: UInt64, version: UInt64) -> Bool:
    """Upstream `key_holds`: whether a packed (key, version) pair still holds."""
    return st.slab.entry_holds(CellKey.unpack(key), version)


def all_hold_generational(st: TrackedState, reads: List[Tuple[UInt64, UInt64]]) -> Bool:
    """Upstream `all_hold_generational`: every recorded (key, version) pair still holds."""
    for r in reads:
        if not key_holds(st, r[0], r[1]):
            return False
    return True


def key_slot(key: UInt64) -> UInt32:
    """Upstream `key_slot`: the slot encoded in a packed cell key."""
    return CellKey.unpack(key).slot


def key_version(version: UInt64) -> UInt64:
    """Upstream `key_version`: the write count of a snapshot, without the dead flag."""
    return version & ~DEAD
