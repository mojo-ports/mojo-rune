# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/residency/heap.rs
# (LruKey, NO_HEAP), crates/rune-image/src/slots.rs (SlotKey, SlotExposure).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared items of the rune-image import cycle (part 72.1), first slice.

Ported so far: `LruKey`, `NO_HEAP`, `SlotKey`, `SlotExposure`, `TailPageMeta` (with
`tail_page_dimensions`, `tail_page_logical_bytes`). The rest of 72.1 (`Slot`, `Slots`,
`HeadArena`, `IndexedMinHeap`, `AnimTrack`, `PendingData`, `PendingWrite`, the svg
and gpu items) is not ported here; see the markers at the end of this file.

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


# Markers: items of 72.1 still to port (each needs a closure, a trait object, Arc or a
# type from a later part):
# - closure-based: IndexedMinHeap (push/pop/update_key take `set_pos: impl FnMut`),
#   HeadArena (its callers pass closures), Slots::retain (`keep: impl FnMut`),
#   Slots::move_slot/insert/remove (take the page slice plus callbacks),
#   dispatch_gpu_upload, svg_rgba_with_size* (closure preflight), rasterize_in_browser.
# - Arc/Weak-based: AnimTrack (Weak<StreamMotion>), PendingData::StreamFrame (Arc<[Mip]>),
#   SvgRasterOptions and DefaultSvgFonts (Arc<[u8]>, Arc<FontSet>), GpuUploadPayload, GpuPinSet.
# - depend on later parts: Slot (FrameInner, ImagePage), PendingData::Frame (FrameData),
#   PendingWrite, can_retain_undrawn_head, migrate_scope, decode_input_web,
#   from_url items, set_default_svg_fonts and the other svg_* functions.
