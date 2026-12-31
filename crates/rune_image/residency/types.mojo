# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/residency/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public types, scope helpers, and head/tail sizing math of the residency module (part 72.10).

Ported so far: `BUDGET_HEAD_THRESHOLD`, `GpuBudget`, `GpuStats`, `HeadLookup`,
`EndFrameBudgetPlan`, `ResidencyEvent`, `device_scope`, `atlas_scope`, `is_budget_head_level`,
`is_budget_tail_level`, `head_mip_count`, `first_tail_level`, `rgba_head_bytes`, `block_head_bytes`,
`next_atlas_id`, `next_gpu_alloc_id`.

Re-imported from rune_image.frame_inner (where they are defined, because `HeadRecord` needs `HeadState`):
`FrameInner`, `HeadArena`, `HeadRecord`, `HeadRegistration`, `HeadState`, `Slot`.

Not ported here:
- `GpuHeadControl` is in shared_types_72_1 (the vtable record), so it is imported from there when a
  later slice needs it.

`next_atlas_id` and `next_gpu_alloc_id` are process-wide atomic counters held in rune_thread
`Global` cells (Mojo 1.3 has no module `var`). Touch them on the main thread before any worker starts (rune_thread rule G1).

Deviations: Rust enums with payloads (`HeadState`, `HeadLookup`, `ResidencyEvent`) are structs with
a `tag`, as in shared_types_72_1. Rust `[u32; 2]` sizes are `(Int, Int)`. Rust `u64` saturating
arithmetic is kept with `_sat_mul` and `_sat_add`.
"""

from std.atomic import Atomic
from rune_image.blocks import BlockFormat, level_byte_len
from rune_image.frame_inner import (
    FrameInner,
    HeadArena,
    HeadRecord,
    HeadRegistration,
    HeadState,
    Slot,
)
from rune_image.mips.dims import mip_dimensions
from rune_thread.global_state import Global


comptime BUDGET_HEAD_THRESHOLD: Int = 64
"""Side-length ceiling for shared tail shelf pages when a GPU residency budget is active."""

comptime DEVICE_SCOPE_BIT: UInt64 = UInt64(1) << 63


@fieldwise_init
struct GpuBudget(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `GpuBudget`: process-wide GPU texture residency budget (bytes)."""

    var resident: UInt64
    var volatile: UInt64


@fieldwise_init
struct GpuStats(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `GpuStats`: process-wide GPU image texture residency snapshot."""

    var resident_bytes: UInt64
    var volatile_bytes: UInt64
    var tail_bytes: UInt64
    var textures: Int
    var unmanaged_bytes: UInt64


@fieldwise_init
struct HeadLookup(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `HeadLookup`: tag 0 `Resident(alloc_id)`, tag 1 `Purged`, tag 2 `Missing`."""

    var tag: Int
    var alloc_id: UInt64

    @staticmethod
    def resident(alloc_id: UInt64) -> HeadLookup:
        return HeadLookup(0, alloc_id)

    @staticmethod
    def purged() -> HeadLookup:
        return HeadLookup(1, 0)

    @staticmethod
    def missing() -> HeadLookup:
        return HeadLookup(2, 0)


@fieldwise_init
struct EndFrameBudgetPlan(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `EndFrameBudgetPlan`. Always 0: tails are freed when their last image handle drops."""

    var excess_tail_bytes: UInt64


@fieldwise_init
struct ResidencyEvent(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `ResidencyEvent`: tag 0 `HeadEvicted(scope, source_id, generation)`, tag 1 `SourceDropped(source_id)`."""

    var tag: Int
    var scope: UInt64
    var source_id: UInt64
    var generation: UInt64


def device_scope(device_key: UInt64) -> UInt64:
    """Rust `device_scope`: scope key for heads owned by a shared GPU device uploader."""
    return DEVICE_SCOPE_BIT | device_key


def atlas_scope(atlas_id: UInt64) -> UInt64:
    """Rust `atlas_scope`: scope key for heads owned by a standalone CPU or headless atlas."""
    return atlas_id & ~DEVICE_SCOPE_BIT


struct _IdCounter(Defaultable, Movable, Deinitable):
    """One process-wide `Atomic[UInt64]` id source, starting at 1."""

    var next: Atomic[UInt64]

    def __init__(out self):
        self.next = Atomic[UInt64](1)


comptime _AtlasIdG = Global["rune_image.residency.types.atlas_id", _IdCounter]
comptime _GpuAllocIdG = Global["rune_image.residency.types.gpu_alloc_id", _IdCounter]


def next_atlas_id() -> UInt64:
    """Rust `next_atlas_id`: process-unique non-zero `ImageAtlas` identity (device bit cleared)."""
    var ptr = _AtlasIdG.get()
    while True:
        var id = ptr[].next.fetch_add(1) & ~DEVICE_SCOPE_BIT
        if id != 0:
            return id


def next_gpu_alloc_id() -> UInt64:
    """Rust `next_gpu_alloc_id`: process-unique non-zero monotonic GPU head allocation identity."""
    var ptr = _GpuAllocIdG.get()
    while True:
        var id = ptr[].next.fetch_add(1)
        if id != 0:
            return id


def is_budget_head_level(w: Int, h: Int) -> Bool:
    """Rust `is_budget_head_level`: `max(w, h) > 64`."""
    return w > BUDGET_HEAD_THRESHOLD or h > BUDGET_HEAD_THRESHOLD


def is_budget_tail_level(w: Int, h: Int) -> Bool:
    """Rust `is_budget_tail_level`: `max(w, h) <= 64`."""
    return not is_budget_head_level(w, h)


def head_mip_count(base_w: Int, base_h: Int, mip_count: Int) -> Int:
    """Rust `head_mip_count`: leading mip levels whose long side exceeds the threshold."""
    var count = 0
    while count < mip_count:
        var d = mip_dimensions(base_w, base_h, count)
        if not is_budget_head_level(d[0], d[1]):
            break
        count += 1
    return count


def first_tail_level(base_w: Int, base_h: Int, mip_count: Int) -> Optional[Tuple[Int, Int, Int]]:
    """Rust `first_tail_level`: `(level, w, h)` of the first tail mip within `0..mip_count`."""
    var head = head_mip_count(base_w, base_h, mip_count)
    if head < mip_count:
        var d = mip_dimensions(base_w, base_h, head)
        if d[0] > 0 and d[1] > 0:
            return Optional[Tuple[Int, Int, Int]]((head, d[0], d[1]))
    return None


def _sat_mul(a: UInt64, b: UInt64) -> UInt64:
    if a != 0 and b > (~UInt64(0)) // a:
        return ~UInt64(0)
    return a * b


def _sat_add(a: UInt64, b: UInt64) -> UInt64:
    if a > (~UInt64(0)) - b:
        return ~UInt64(0)
    return a + b


def rgba_head_bytes(base_w: Int, base_h: Int, mip_count: Int) -> UInt64:
    """Rust `rgba_head_bytes`: exact RGBA8 byte sum of the head mip levels."""
    var head = head_mip_count(base_w, base_h, mip_count)
    var total = UInt64(0)
    for lv in range(head):
        var d = mip_dimensions(base_w, base_h, lv)
        total = _sat_add(total, _sat_mul(_sat_mul(UInt64(d[0]), UInt64(d[1])), UInt64(4)))
    return total


def block_head_bytes(format: BlockFormat, base_w: Int, base_h: Int, mip_count: Int) -> UInt64:
    """Rust `block_head_bytes`: exact block-compressed byte sum of the head mip levels.

    `level_byte_len` returns -1 where Rust returns `None`, and those levels add nothing."""
    var head = head_mip_count(base_w, base_h, mip_count)
    var total = UInt64(0)
    for lv in range(head):
        var d = mip_dimensions(base_w, base_h, lv)
        var bytes = level_byte_len(format, d[0], d[1])
        if bytes >= 0:
            total = _sat_add(total, UInt64(bytes))
    return total
