# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/pixels.rs (FrameInner),
# crates/rune-image/src/residency/types.rs (HeadRegistration), crates/rune-image/src/residency.rs
# (HeadRecord), crates/rune-image/src/residency/heap.rs (HeadArena) and crates/rune-image/src/slots.rs
# (Slot). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared frame state and head records of the rune-image residency graph (part 72.15, FrameInner).

Deviations:
- Rust `Arc<FrameInner>` / `Weak<FrameInner>` are `rune_port_rt.arc` `Arc` / `Weak`. `Arc::get` copies,
  so the mutable state lives in an `ArcPointer[FrameState]` cell that every copy of `FrameInner` shares.
  Copies therefore see each other's writes, as `Arc` clones see one `Mutex<Frame>` upstream.
- The `Mutex` and `Atomic*` mirrors are plain fields (thread rule 1: single-threaded port).
- `on_reload` (a Rust closure) is not stored. Only its presence (`has_on_reload`) is tracked, and
  `request_gpu_only_reload` returns whether the caller must invoke the callback.
- `FrameData` (the pixel bytes, GPU-only lease bytes), the `ticket` latest-wins counter, and the
  `derived` wake sources and `gpu`/`image_state` back-references are not ported here.
- `HeadRecord` omits `drawn_this_frame`, `pinned_for_submit` and `shown_last_frame` (SmallAtlasSet,
  not ported yet). `HeadState` is defined here, because `HeadRecord.volatile` needs it and this file
  cannot import residency/types.mojo (which imports this file). residency/types.mojo re-imports it.
- `Slot.exposure` uses `SlotExposure` from shared_types_72_1.
- `HeadArena` keeps the upstream slot/free-list/index layout with a `Dict` index. Its closure-based
  methods (`lru_heap_and_heads`, `retain`) are not ported.
"""

from std.hash import Hashable, Hasher
from std.memory import ArcPointer

from rune_port_rt.arc import Arc, Weak
from rune_image.shared_types_72_1 import GpuHeadControl, SlotExposure


@fieldwise_init
struct FrameState(Copyable, Movable):
    """The mutable part of `Frame` (the pixel bytes live outside this struct)."""

    var width: Int
    var height: Int
    var generation: UInt64
    var gpu_only_released: Bool
    var has_on_reload: Bool
    var reload_requested: Bool
    var reload_episode: Bool
    var animated: Bool


struct FrameInner(Copyable, Movable):
    """Rust `FrameInner`: identity plus a shared cell for the mutable frame state."""

    var source_id: UInt64
    var state: ArcPointer[FrameState]

    def __init__(out self, source_id: UInt64, width: Int, height: Int, generation: UInt64):
        self.source_id = source_id
        self.state = ArcPointer[FrameState](
            FrameState(width, height, generation, False, False, False, False, False)
        )

    def __init__(out self, *, copy: Self):
        self.source_id = copy.source_id
        self.state = copy.state.copy()

    def __init__(out self, *, deinit move: Self):
        self.source_id = move.source_id
        self.state = move.state^

    def generation(self) -> UInt64:
        """Rust `FrameInner::generation` mirror: the current frame generation."""
        return self.state[].generation

    def size(self) -> Tuple[Int, Int]:
        return (self.state[].width, self.state[].height)

    def bump_generation(self) -> UInt64:
        """Advances the generation for a full-frame update and returns the new value."""
        self.state[].generation += 1
        return self.state[].generation

    def set_animated(self, animated: Bool):
        self.state[].animated = animated

    def is_animated(self) -> Bool:
        return self.state[].animated

    def set_on_reload_registered(self, registered: Bool):
        """Rust `on_reload`: records whether a callback is registered (`has_on_reload` mirror)."""
        self.state[].has_on_reload = registered

    def is_gpu_only_released(self) -> Bool:
        return self.state[].gpu_only_released

    def is_gpu_only_reloadable(self) -> Bool:
        """Released GPU-only RGBA with an `on_reload` callback registered."""
        return self.state[].gpu_only_released and self.state[].has_on_reload

    def mark_gpu_only_released(self):
        """Rust `release_gpu_only_rgba`: sets the released mirror once the CPU bytes are dropped."""
        self.state[].gpu_only_released = True

    def request_gpu_only_reload(self) -> Bool:
        """Rust `request_gpu_only_reload` latch.

        Latches `reload_requested` and `reload_episode` once per release episode. Returns True when
        the caller must invoke the `on_reload` callback (released, callback registered, not yet latched).
        """
        if not self.state[].gpu_only_released or self.state[].reload_episode:
            return False
        self.state[].reload_requested = True
        self.state[].reload_episode = True
        return self.state[].has_on_reload

    def needs_reload(self) -> Bool:
        return self.state[].reload_requested

    def take_reload_requested(self) -> Bool:
        """Returns the reload latch and clears it in one step (`Pixels::take_reload_requested`)."""
        var was = self.state[].reload_requested
        self.state[].reload_requested = False
        return was

    def rearm_gpu_only_reload(self):
        """Clears the reload latch while the CPU bytes stay released (`Pixels::rearm_gpu_only_reload`)."""
        if self.state[].gpu_only_released:
            self.state[].reload_requested = False
            self.state[].reload_episode = False


@fieldwise_init
struct HeadKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """Rust `HeadKey { scope, source_id }`."""

    var scope: UInt64
    var source_id: UInt64

    def __eq__(self, other: HeadKey) -> Bool:
        return self.scope == other.scope and self.source_id == other.source_id

    def __hash__[H: Hasher](self, mut hasher: H):
        self.scope.__hash__(hasher)
        self.source_id.__hash__(hasher)


@fieldwise_init
struct HeadRegistration(Copyable, Movable):
    """Rust `HeadRegistration`: what a head reports to the residency budget on registration."""

    var scope: UInt64
    var source_id: UInt64
    var generation: UInt64
    var bytes: UInt64
    var live: Weak[FrameInner]
    var atlas_id: Optional[UInt64]
    var control: Optional[GpuHeadControl]
    var supports_purgeable: Bool


@fieldwise_init
struct HeadState(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `HeadState`: tag 0 `Resident`, tag 1 `Volatile`."""

    var tag: Int

    @staticmethod
    def resident() -> HeadState:
        return HeadState(0)

    @staticmethod
    def volatile() -> HeadState:
        return HeadState(1)


@fieldwise_init
struct HeadRecord(Copyable, Movable):
    """Rust `HeadRecord` (see the deviations in the module docstring)."""

    var generation: UInt64
    var alloc_id: UInt64
    var bytes: UInt64
    var last_touch: UInt64
    var heap_pos: UInt32
    var volatile: HeadState
    var live: Weak[FrameInner]
    var control: Optional[GpuHeadControl]
    var supports_purgeable: Bool


@fieldwise_init
struct Slot(Copyable, Movable):
    """Rust `Slot`: one atlas slot. `live` is the weak edge to the owning frame."""

    var page: Int
    var x: UInt32
    var y: UInt32
    var w: UInt32
    var h: UInt32
    var generation: UInt64
    var gpu_alloc_id: UInt64
    var upload_rev: UInt64
    var frame: Int
    var live: Weak[FrameInner]
    var exposure: SlotExposure
    var last_frame: UInt64
    var relocate: Bool


struct HeadArena(Movable):
    """Rust `HeadArena`: slot vector with a free list, plus a key-to-slot index."""

    var slots: List[Optional[HeadRecord]]
    var keys: List[HeadKey]
    var free: List[Int]
    var index: Dict[HeadKey, Int]

    def __init__(out self):
        self.slots = List[Optional[HeadRecord]]()
        self.keys = List[HeadKey]()
        self.free = List[Int]()
        self.index = Dict[HeadKey, Int]()

    def len(self) -> Int:
        return len(self.index)

    def contains(self, key: HeadKey) -> Bool:
        return key in self.index

    def get(self, key: HeadKey) raises -> Optional[HeadRecord]:
        """Copy of the record for `key`, or None (Rust `HeadArena::get`)."""
        if key not in self.index:
            return None
        var slot = self.index[key]
        return self.slots[slot].copy()

    def insert(mut self, key: HeadKey, var rec: HeadRecord) raises -> Int:
        """Inserts a new record and returns its slot. Raises on a duplicate key."""
        if key in self.index:
            raise Error("residency head arena: duplicate key")
        var slot: Int
        if len(self.free) > 0:
            slot = self.free.pop()
            self.slots[slot] = Optional[HeadRecord](rec^)
            self.keys[slot] = key
        else:
            slot = len(self.slots)
            self.slots.append(Optional[HeadRecord](rec^))
            self.keys.append(key)
        self.index[key] = slot
        return slot

    def remove(mut self, key: HeadKey) raises -> Optional[HeadRecord]:
        """Removes and returns the record for `key`, freeing its slot (Rust `remove_slot`)."""
        if key not in self.index:
            return None
        var slot = self.index.pop(key)
        var rec = self.slots[slot].copy()
        self.slots[slot] = None
        self.free.append(slot)
        return rec^
