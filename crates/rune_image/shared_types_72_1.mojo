# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/residency/heap.rs
# (LruKey, NO_HEAP), crates/rune-image/src/slots.rs (SlotKey, SlotExposure).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared items of the rune-image import cycle (part 72.1), first slice.

Ported so far: `LruKey`, `NO_HEAP`, `SlotKey`, `SlotExposure`, `TailPageMeta` (with
`tail_page_dimensions`, `tail_page_logical_bytes`), `DecodeFailure`, `IndexedMinHeap`, and the
`GpuHeadControl` vtable record (`GpuHeadControlImpl` trait, `make_gpu_head_control`). The rest of
72.1 (`Slot`, `Slots`, `HeadArena`, `AnimTrack`, `PendingData`, `PendingWrite`, the svg and
other gpu items) is not ported here; see the markers at the end of this file.

Deviations (Mojo 1.3 has no tuple ordering or hashing used here, no closures, no trait objects):
- Rust tuple `LruKey = (u64, u64, u64)` is a struct with the same field order; `lt` is the Rust
  lexicographic `Ord` on the tuple.
- Rust tuple `SlotKey = (u64, usize)` is a struct with the same field order; `Int` stands for
  `usize` (the Rust table index is never above `Int.MAX`).
- Rust `enum SlotExposure` with a payload (`Settled { on_screen }`) is a struct with a `tag`
  (0 Cold, 1 OffscreenTouched, 2 VisibleTouched, 3 Settled) and an `on_screen` flag that is only
  meaningful for tag 3. The methods keep the Rust transitions one for one.
"""

from std.hash import Hashable, Hasher
from std.memory import ArcPointer

from rune_port_rt.`fn` import Fn2
from rune_port_rt.dyn_fn import DynFn0, RcDynFn0

from rune_image.blocks import BlockFormat, BlockKind, block_dimensions, level_byte_len
from rune_image.lib import ImageError


comptime NO_HEAP: UInt32 = UInt32(4294967295)
"""Sentinel `HeadRecord::heap_pos` meaning the record is in neither LRU heap (`u32::MAX`)."""


@fieldwise_init
struct LruKey(Copyable, ImplicitlyCopyable, Equatable):
    """Total ordering key `(last_touch, source_id, scope)` of both residency LRU heaps."""

    var last_touch: UInt64
    var source_id: UInt64
    var scope: UInt64

    def lt(self, other: LruKey) -> Bool:
        """Rust tuple `Ord::lt` on `(last_touch, source_id, scope)`."""
        if self.last_touch != other.last_touch:
            return self.last_touch < other.last_touch
        if self.source_id != other.source_id:
            return self.source_id < other.source_id
        return self.scope < other.scope

    def __eq__(self, other: LruKey) -> Bool:
        return (
            self.last_touch == other.last_touch
            and self.source_id == other.source_id
            and self.scope == other.scope
        )


@fieldwise_init
struct SlotKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """Rust `SlotKey = (u64, usize)`: the source id and the slot's scope/index."""

    var source: UInt64
    var index: Int

    def __eq__(self, other: SlotKey) -> Bool:
        return self.source == other.source and self.index == other.index

    def __hash__[H: Hasher](self, mut hasher: H):
        self.source.__hash__(hasher)
        self.index.__hash__(hasher)


@fieldwise_init
struct SlotExposure(Copyable, ImplicitlyCopyable, Equatable):
    """Explicit visibility and frame-residency lifecycle for one atlas slot (Rust enum).

    Tags: 0 `Cold` (default), 1 `OffscreenTouched`, 2 `VisibleTouched`, 3 `Settled`.
    `on_screen` is the payload of `Settled` and is False for the other tags.
    """

    var tag: UInt8
    var on_screen: Bool

    @staticmethod
    def cold() -> SlotExposure:
        return SlotExposure(UInt8(0), False)

    @staticmethod
    def offscreen_touched() -> SlotExposure:
        return SlotExposure(UInt8(1), False)

    @staticmethod
    def visible_touched() -> SlotExposure:
        return SlotExposure(UInt8(2), False)

    @staticmethod
    def settled(on_screen: Bool) -> SlotExposure:
        return SlotExposure(UInt8(3), on_screen)

    @staticmethod
    def from_touched(touched: Bool) -> SlotExposure:
        """Rust `from_touched`: `VisibleTouched` if touched, else `Cold`."""
        if touched:
            return SlotExposure.visible_touched()
        return SlotExposure.cold()

    def __eq__(self, other: SlotExposure) -> Bool:
        if self.tag != other.tag:
            return False
        if self.tag == UInt8(3):
            return self.on_screen == other.on_screen
        return True

    def is_touched(self) -> Bool:
        return self.tag == UInt8(1) or self.tag == UInt8(2)

    def is_shown(self) -> Bool:
        return self.tag == UInt8(3)

    def is_active(self) -> Bool:
        return self.tag != UInt8(0)

    def touch(mut self, on_screen: Bool) -> Bool:
        """Marks the slot drawn this frame; `on_screen` upgrades an earlier `OffscreenTouched`.

        Returns whether the slot was already touched.
        """
        var was = self.is_touched()
        if self.tag == UInt8(2) or on_screen:
            self = SlotExposure.visible_touched()
        else:
            self = SlotExposure.offscreen_touched()
        return was

    def finish_frame(mut self) -> Bool:
        """Completes the frame: touched slots settle with their visibility, others go `Cold`."""
        if self.tag == UInt8(2):
            self = SlotExposure.settled(True)
            return True
        if self.tag == UInt8(1):
            self = SlotExposure.settled(False)
            return True
        self = SlotExposure.cold()
        return False

    def clear_shown(mut self):
        if self.is_shown():
            self = SlotExposure.cold()

    def set_settled_on_screen(mut self, on_screen: Bool):
        if self.is_shown():
            self = SlotExposure.settled(on_screen)


@fieldwise_init
struct TailPageMeta(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `enum TailPageMeta` (shelf/tail.rs): `Rgba8` or `Block { format, srgb, premultiplied }`.

    `is_block` is the variant tag. For `Rgba8` the `format`, `srgb` and `premultiplied` fields
    are unused and hold fixed defaults, so equal Rust values give equal Mojo values.
    """

    var is_block: Bool
    var format: BlockFormat
    var srgb: Bool
    var premultiplied: Bool

    @staticmethod
    def rgba8() -> TailPageMeta:
        return TailPageMeta(False, BlockFormat(BlockKind.Bc7, 4, 4), False, False)

    @staticmethod
    def block(format: BlockFormat, srgb: Bool, premultiplied: Bool) -> TailPageMeta:
        return TailPageMeta(True, format, srgb, premultiplied)

    def __eq__(self, other: TailPageMeta) -> Bool:
        if self.is_block != other.is_block:
            return False
        if not self.is_block:
            return True
        return self.format == other.format and self.srgb == other.srgb and self.premultiplied == other.premultiplied


def tail_page_dimensions(meta: TailPageMeta) -> Tuple[Int, Int]:
    """Rust `tail_page_dimensions`: fixed `(width, height)` of one shared tail page of `meta`."""
    if not meta.is_block:
        return (256, 256)
    var d = block_dimensions(meta.format)
    var bw = d[0]
    var bh = d[1]
    var w = max((512 // bw) * bw, bw)
    var h = max((512 // bh) * bh, bh)
    return (w, h)


def tail_page_logical_bytes(meta: TailPageMeta) -> Int:
    """Rust `tail_page_logical_bytes`: GPU byte size of one shared tail page (`unwrap_or(0)` for blocks)."""
    var d = tail_page_dimensions(meta)
    if not meta.is_block:
        return d[0] * d[1] * 4
    var n = level_byte_len(meta.format, d[0], d[1])
    if n < 0:
        return 0
    return n


@fieldwise_init
struct DecodeFailure(Copyable, Movable):
    """Rust `DecodeFailure { error, not_found }` (lib.rs, `runtime` feature).

    `not_found` marks a missing source. Rust's constructor `not_found(msg)` is `missing` here,
    because Mojo does not allow a static method with the same name as a field.
    """

    var error: ImageError
    var not_found: Bool

    @staticmethod
    def missing(msg: String) -> DecodeFailure:
        """Rust `DecodeFailure::not_found(msg)`: `not_found` is True."""
        return DecodeFailure(ImageError(msg), True)

    @staticmethod
    def from_error(var error: ImageError) -> DecodeFailure:
        """Rust `From<ImageError>`: `not_found` is False."""
        return DecodeFailure(error^, False)


@fieldwise_init
struct _HeapEntry(Copyable, ImplicitlyCopyable):
    """One `(LruKey, slot)` pair of `IndexedMinHeap`."""

    var key: LruKey
    var slot: UInt32


struct IndexedMinHeap(Movable):
    """Contiguous binary min-heap of `(LruKey, slot)` with back-indices kept in sync.

    Rust `set_pos: impl FnMut(u32, u32)` is `set_pos: Fn2[UInt32, UInt32, NoneType, E]` (called as
    `set_pos(slot, pos)`); the closure is passed down, never stored. The Rust `to_u32` overflow
    check is not repeated (the heap is never built near `u32::MAX` entries).
    """

    var entries: List[_HeapEntry]

    def __init__(out self):
        self.entries = List[_HeapEntry]()

    def peek_slot(self) -> Optional[UInt32]:
        if len(self.entries) == 0:
            return None
        return self.entries[0].slot

    def push[E: Copyable & Deinitable](
        mut self, key: LruKey, slot: UInt32, set_pos: Fn2[UInt32, UInt32, NoneType, E]
    ):
        var pos = len(self.entries)
        self.entries.append(_HeapEntry(key, slot))
        self._sift_up(pos, set_pos)

    def pop[E: Copyable & Deinitable](
        mut self, set_pos: Fn2[UInt32, UInt32, NoneType, E]
    ) -> Optional[_HeapEntry]:
        if len(self.entries) == 0:
            return None
        return self._remove_at(0, set_pos)

    def remove[E: Copyable & Deinitable](
        mut self, pos: UInt32, set_pos: Fn2[UInt32, UInt32, NoneType, E]
    ):
        if pos == NO_HEAP or Int(pos) >= len(self.entries):
            return
        _ = self._remove_at(Int(pos), set_pos)

    def update_key[E: Copyable & Deinitable](
        mut self, pos: UInt32, new_key: LruKey, set_pos: Fn2[UInt32, UInt32, NoneType, E]
    ):
        if pos == NO_HEAP or Int(pos) >= len(self.entries):
            return
        var idx = Int(pos)
        var old_key = self.entries[idx].key
        if new_key == old_key:
            return
        self.entries[idx].key = new_key
        if new_key.lt(old_key):
            self._sift_up(idx, set_pos)
        else:
            self._sift_down(idx, set_pos)

    def clear(mut self):
        self.entries.clear()

    def _remove_at[E: Copyable & Deinitable](
        mut self, idx: Int, set_pos: Fn2[UInt32, UInt32, NoneType, E]
    ) -> _HeapEntry:
        # Rust `swap_remove`: the last entry fills the hole.
        var removed = self.entries[idx]
        var last = self.entries.pop()
        if idx < len(self.entries):
            self.entries[idx] = last
        set_pos(removed.slot, NO_HEAP)
        if idx < len(self.entries):
            if self.entries[idx].key.lt(removed.key):
                self._sift_up(idx, set_pos)
            else:
                self._sift_down(idx, set_pos)
        return removed

    def _sift_up[E: Copyable & Deinitable](
        mut self, start: Int, set_pos: Fn2[UInt32, UInt32, NoneType, E]
    ):
        var pos = start
        var entry = self.entries[pos]
        while pos > 0:
            var parent = (pos - 1) // 2
            var moved = self.entries[parent]
            if not entry.key.lt(moved.key):
                break
            self.entries[pos] = moved
            set_pos(moved.slot, UInt32(pos))
            pos = parent
        self.entries[pos] = entry
        set_pos(entry.slot, UInt32(pos))

    def _sift_down[E: Copyable & Deinitable](
        mut self, start: Int, set_pos: Fn2[UInt32, UInt32, NoneType, E]
    ):
        var pos = start
        var n = len(self.entries)
        var entry = self.entries[pos]
        while True:
            var left = 2 * pos + 1
            if left >= n:
                break
            var right = left + 1
            var smallest = left
            if right < n and self.entries[right].key.lt(self.entries[left].key):
                smallest = right
            var moved = self.entries[smallest]
            if not moved.key.lt(entry.key):
                break
            self.entries[pos] = moved
            set_pos(moved.slot, UInt32(pos))
            pos = smallest
        self.entries[pos] = entry
        set_pos(entry.slot, UInt32(pos))


trait GpuHeadControlImpl(Movable, Deinitable):
    """Rust `trait GpuHeadControl` (residency/types.rs): the four methods a backend implements.

    Rust's default `purge_empty_for_test` (returns false) is written out by each implementor.
    """

    def set_volatile(self) -> Bool:
        ...

    def make_non_volatile(self) -> Bool:
        ...

    def purge_empty_for_test(self) -> Bool:
        ...

    def release(self):
        ...


@fieldwise_init
struct GpuHeadControl(Copyable):
    """Class C vtable record for Rust `Arc<dyn GpuHeadControl>` (no GPU call is made in rune_image).

    Each field is an `RcDynFn0` over one shared implementor, so copies of the record share one
    object, as `Arc<dyn ..>` does. Non-raising, because upstream calls these from lifecycle code
    with no `catch_unwind`.
    """

    var set_volatile: RcDynFn0[Bool]
    var make_non_volatile: RcDynFn0[Bool]
    var purge_empty_for_test: RcDynFn0[Bool]
    var release: RcDynFn0[NoneType]


def make_gpu_head_control[T: GpuHeadControlImpl](var v: T) -> GpuHeadControl:
    """Rust `Arc::new(v) as Arc<dyn GpuHeadControl>`: the record shares one boxed `v`."""
    var rc = ArcPointer[T](v^)

    def sv() {var rc} -> Bool:
        return rc[].set_volatile()

    def mk() {var rc} -> Bool:
        return rc[].make_non_volatile()

    def pe() {var rc} -> Bool:
        return rc[].purge_empty_for_test()

    def rel() {var rc} -> None:
        rc[].release()

    return GpuHeadControl(
        RcDynFn0[Bool](DynFn0[Bool](sv)),
        RcDynFn0[Bool](DynFn0[Bool](mk)),
        RcDynFn0[Bool](DynFn0[Bool](pe)),
        RcDynFn0[NoneType](DynFn0[NoneType](rel)),
    )


# Markers: items of 72.1 still to port (each needs a closure, a trait object, Arc or a
# type from a later part):
# - closure-based: HeadArena (its callers pass closures), Slots::retain (`keep: impl FnMut`),
#   Slots::move_slot/insert/remove (take the page slice plus callbacks),
#   dispatch_gpu_upload, svg_rgba_with_size* (closure preflight), rasterize_in_browser.
# - Arc/Weak-based: AnimTrack (Weak<StreamMotion>), PendingData::StreamFrame (Arc<[Mip]>),
#   SvgRasterOptions and DefaultSvgFonts (Arc<[u8]>, Arc<FontSet>), GpuUploadPayload, GpuPinSet.
# - depend on later parts: Slot (FrameInner, ImagePage), PendingData::Frame (FrameData),
#   PendingWrite, can_retain_undrawn_head, migrate_scope, decode_input_web,
#   from_url items, set_default_svg_fonts and the other svg_* functions.
