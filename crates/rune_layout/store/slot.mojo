# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/slot.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Slot topology metadata, resolved box geometry helpers and growth sizing.

Ported: `SlotMeta` (8-byte hot topology word: child length, style flags and dirty bits), the
style-flag constants it packs, `BoxLayout` helpers (`finite_inset_side`, `bit_eq`) and the
quarter-octave capacity rule. Not ported here: `SlotId` (it lives in `rune_layout.store` until
that module is split) and `SlotChildIter` (the children arena is a `List` in `LayoutStore`). The
`LayoutStyle::compute_style_flags` derivation is `store.simple_box.style_flags_mask`; the store keeps
one `SlotMeta` per slot in `LayoutStore.meta`, synced to its style (`slot_meta_synced`).
"""
from std.memory import bitcast
from rune_layout.types import BoxLayout

# Cache and style mask bits (upstream style/mod.rs). Bit 3 (STYLE_SIMPLE_BOX) and the default mask
# are not in `solver.mojo`, which only defines the three CACHE_* bits.
comptime CACHE_IGNORE_PW: UInt8 = 1
comptime CACHE_IGNORE_PH: UInt8 = 2
comptime CACHE_MAY_CLAMP_PW: UInt8 = 4
comptime STYLE_SIMPLE_BOX: UInt8 = 8
comptime DEFAULT_STYLE_FLAGS_U8: UInt8 = CACHE_IGNORE_PW | CACHE_IGNORE_PH | STYLE_SIMPLE_BOX

comptime HAS_CTX_BIT: UInt32 = 1 << 31
comptime MUTATED_BIT: UInt32 = 1 << 30
comptime COMMIT_DIRTY_BIT: UInt32 = 1 << 29
comptime ANCESTORS_STALE_BIT: UInt32 = 1 << 28
comptime OOF_ONLY_DIRTY_BIT: UInt32 = 1 << 27
comptime HIDDEN_CLEARED_BIT: UInt32 = 1 << 26
comptime STYLE_FLAGS_SHIFT: UInt32 = 22
comptime STYLE_IGNORES_PH_BIT: UInt32 = UInt32(CACHE_IGNORE_PH) << STYLE_FLAGS_SHIFT
comptime STYLE_SIMPLE_BOX_BIT: UInt32 = UInt32(STYLE_SIMPLE_BOX) << STYLE_FLAGS_SHIFT
comptime STYLE_FLAGS_MASK: UInt32 = UInt32(0b1111) << STYLE_FLAGS_SHIFT
comptime DEFAULT_STYLE_FLAGS: UInt32 = UInt32(DEFAULT_STYLE_FLAGS_U8) << STYLE_FLAGS_SHIFT
comptime CHILD_LEN_MASK: UInt32 = ~(
    HAS_CTX_BIT
    | MUTATED_BIT
    | COMMIT_DIRTY_BIT
    | ANCESTORS_STALE_BIT
    | OOF_ONLY_DIRTY_BIT
    | HIDDEN_CLEARED_BIT
    | STYLE_FLAGS_MASK
)

def encode_style_flags(flags: UInt8) -> UInt32:
    """Encodes the 4-bit style mask into `SlotMeta` bits 22..26."""
    return (UInt32(flags) << STYLE_FLAGS_SHIFT) & STYLE_FLAGS_MASK


@fieldwise_init
struct SlotMeta(Copyable, ImplicitlyCopyable):
    """8-byte hot topology, precomputed style and dirty metadata (upstream `#[repr(C)]`, 8 bytes).

    Bits 0..22 of `len_and_flags` are `child_len`; bits 22..26 the precomputed style flags;
    bit 26 HIDDEN_CLEARED, 27 OOF_ONLY_DIRTY, 28 ANCESTORS_STALE, 29 COMMIT_DIRTY, 30 MUTATED,
    31 HAS_CTX.
    """

    var child_start: UInt32
    var len_and_flags: UInt32

    @staticmethod
    def empty() -> SlotMeta:
        return SlotMeta(0, DEFAULT_STYLE_FLAGS)

    def child_len(self) -> UInt32:
        return self.len_and_flags & CHILD_LEN_MASK

    def has_context(self) -> Bool:
        return (self.len_and_flags & HAS_CTX_BIT) != 0

    def has_mutated(self) -> Bool:
        return (self.len_and_flags & MUTATED_BIT) != 0

    def is_commit_dirty(self) -> Bool:
        return (self.len_and_flags & COMMIT_DIRTY_BIT) != 0

    def has_ancestors_stale(self) -> Bool:
        return (self.len_and_flags & ANCESTORS_STALE_BIT) != 0

    def is_oof_only_dirty(self) -> Bool:
        return (self.len_and_flags & OOF_ONLY_DIRTY_BIT) != 0

    def is_hidden_cleared(self) -> Bool:
        return (self.len_and_flags & HIDDEN_CLEARED_BIT) != 0

    def clear_hidden_cleared(mut self):
        self.len_and_flags &= ~HIDDEN_CLEARED_BIT

    def style_flags(self) -> UInt32:
        return self.len_and_flags & STYLE_FLAGS_MASK

    def cache_flags(self) -> UInt8:
        return UInt8((self.len_and_flags >> STYLE_FLAGS_SHIFT) & 0b111)

    def ignores_parent_height(self) -> Bool:
        return (self.len_and_flags & STYLE_IGNORES_PH_BIT) != 0

    def is_simple_box(self) -> Bool:
        return (self.len_and_flags & STYLE_SIMPLE_BOX_BIT) != 0

    def set_style_flags(mut self, flags: UInt32):
        self.len_and_flags = (self.len_and_flags & ~STYLE_FLAGS_MASK) | (flags & STYLE_FLAGS_MASK)


def finite_inset_side(padding: Float32, border: Float32) -> Float32:
    """`padding + border` with each side clamped to >= 0 and non-finite sides treated as 0.

    A sum that overflows to infinity becomes `Float32.max_finite`, as upstream's `f32::MAX`.
    """
    var p: Float32 = 0.0
    if padding == padding and abs(padding) <= Float32.max_finite:
        p = max(padding, Float32(0.0))
    var b: Float32 = 0.0
    if border == border and abs(border) <= Float32.max_finite:
        b = max(border, Float32(0.0))
    var s = p + b
    if s == s and abs(s) <= Float32.max_finite:
        return s
    return Float32.max_finite


def box_bit_eq(a: BoxLayout, b: BoxLayout) -> Bool:
    """Bit-pattern equality of two `BoxLayout`s (upstream `BoxLayout::bit_eq`): NaN equals NaN, -0.0 differs from 0.0."""
    return (
        bitcast[DType.uint32](a.x) == bitcast[DType.uint32](b.x)
        and bitcast[DType.uint32](a.y) == bitcast[DType.uint32](b.y)
        and bitcast[DType.uint32](a.w) == bitcast[DType.uint32](b.w)
        and bitcast[DType.uint32](a.h) == bitcast[DType.uint32](b.h)
        and bitcast[DType.uint32](a.inset_l) == bitcast[DType.uint32](b.inset_l)
        and bitcast[DType.uint32](a.inset_t) == bitcast[DType.uint32](b.inset_t)
        and bitcast[DType.uint32](a.inset_r) == bitcast[DType.uint32](b.inset_r)
        and bitcast[DType.uint32](a.inset_b) == bitcast[DType.uint32](b.inset_b)
    )


def ceil_quarter_octave(n: Int) -> Int:
    """Rounds `n` up to a multiple of a quarter of its leading power of two (n <= 4 unchanged)."""
    if n <= 4:
        return n
    var msb = 0
    var t = n
    while t > 1:
        t >>= 1
        msb += 1
    var step = 1 << (msb - 2)
    var mask = step - 1
    return (n + mask) & ~mask
