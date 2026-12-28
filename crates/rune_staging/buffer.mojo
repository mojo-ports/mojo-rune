# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/buffer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deviations (single-threaded port, no GPU in this slice):
# - `GrowBuffer` and `Readback` hold a size-only stand-in for `rune_gpu::Buffer` (the byte size
#   of the allocation, `buffer.size()` in Rust). No `Device`, `label` or `usage` is stored, since
#   there is no GPU allocation yet. The grow, shrink and cooldown logic is unchanged, so the
#   GPU-free analogs of the Rust buffer tests run on it. Same stand-in rule as ring.mojo `Chunk`.
# - `CooldownState`, `CooldownEvent` and `ShrinkPlan` are structs with a tag field, not Rust enums
#   with payloads. `CooldownEffect::Shrink(n)` is `Optional[UInt64]`.
# - Rust `usize` item counts and capacities are `UInt64`; `usize::MAX` is `0xFFFFFFFFFFFFFFFF`.
#   `checked_*` and `saturating_*` helpers are written out by hand (no wrapping or saturating
#   operators are used).
# - `ensure` returns `Bool` (true when the buffer was replaced). The Rust `&mut Device` argument
#   is dropped with the stand-in.
# - `Readback` copy and map functions (`copy_from*`, `try_take_mapped*`, `read`, `try_read`) need
#   a GPU encoder and mapped buffer, so they are deferred to slice 5 (GPU-backed tests).
# - `unpad_rows` raises where Rust panics (`expect`); `try_unpad_rows` returns `Optional`.
"""Non-generic growable GPU buffers (size-only stand-in) and 2D readback row math."""

comptime COOLDOWN_SHRINK_TICKS: UInt8 = 4
comptime GROW_GEOMETRIC_THRESHOLD_BYTES: UInt64 = 512 << 10
comptime GROW_MIN_ITEM_QUANTUM: UInt64 = 256
comptime GROW_MIN_BYTE_QUANTUM: UInt64 = 32 << 10
comptime COPY_BYTES_PER_ROW_ALIGNMENT: UInt64 = 256
comptime U64_MAX: UInt64 = 0xFFFFFFFFFFFFFFFF
comptime U32_MAX: UInt64 = 0xFFFFFFFF

# CooldownState tags.
comptime CD_ACTIVE: UInt8 = 0
comptime CD_QUIET: UInt8 = 1
comptime CD_READY: UInt8 = 2

# CooldownEvent tags.
comptime EV_DEMAND: UInt8 = 0
comptime EV_REALLOCATED: UInt8 = 1
comptime EV_TRIM_TICK: UInt8 = 2

# ShrinkPlan tags.
comptime PLAN_NONE: UInt8 = 0
comptime PLAN_IMMEDIATE: UInt8 = 1
comptime PLAN_COOLDOWN: UInt8 = 2


def _checked_mul(a: UInt64, b: UInt64) -> Optional[UInt64]:
    """Rust `u64::checked_mul`."""
    if a != 0 and b > U64_MAX // a:
        return None
    return a * b


def _checked_add(a: UInt64, b: UInt64) -> Optional[UInt64]:
    """Rust `u64::checked_add`."""
    if b > U64_MAX - a:
        return None
    return a + b


def _saturating_mul(a: UInt64, b: UInt64) -> UInt64:
    """Rust `u64::saturating_mul`."""
    var r = _checked_mul(a, b)
    if r:
        return r.value()
    return U64_MAX


def _saturating_add(a: UInt64, b: UInt64) -> UInt64:
    """Rust `u64::saturating_add`."""
    var r = _checked_add(a, b)
    if r:
        return r.value()
    return U64_MAX


def _checked_next_power_of_two(x: UInt64) -> Optional[UInt64]:
    """Rust `u64::checked_next_power_of_two`: smallest power of two >= x, None on overflow."""
    if x <= 1:
        return UInt64(1)
    var p: UInt64 = 1
    while p < x:
        if p > (U64_MAX >> 1):
            return None
        p = p << 1
    return p


def _checked_next_multiple_of(x: UInt64, m: UInt64) -> Optional[UInt64]:
    """Rust `u64::checked_next_multiple_of` for a non-zero `m`."""
    if m == 0:
        return None
    var r = x % m
    if r == 0:
        return x
    return _checked_add(x, m - r)


def _div_ceil(a: UInt64, b: UInt64) -> UInt64:
    """Rust `u64::div_ceil` for a non-zero `b`."""
    var q = a // b
    if a % b != 0:
        q += 1
    return q


struct CooldownState(Copyable, ImplicitlyCopyable, Equatable):
    """Explicit cooldown state machine for 2x power-of-two shrink on `GrowBuffer`.

    `streak` is used by `CD_QUIET`; `target` by `CD_READY` (the Rust `target_capacity`)."""
    var kind: UInt8
    var streak: UInt8
    var target: UInt64

    def __init__(out self, kind: UInt8, streak: UInt8, target: UInt64):
        self.kind = kind
        self.streak = streak
        self.target = target

    @staticmethod
    def active() -> CooldownState:
        return CooldownState(CD_ACTIVE, 0, 0)

    @staticmethod
    def quiet(streak: UInt8) -> CooldownState:
        return CooldownState(CD_QUIET, streak, 0)

    @staticmethod
    def ready(target: UInt64) -> CooldownState:
        return CooldownState(CD_READY, 0, target)

    def __eq__(self, other: CooldownState) -> Bool:
        if self.kind != other.kind:
            return False
        if self.kind == CD_QUIET:
            return self.streak == other.streak
        if self.kind == CD_READY:
            return self.target == other.target
        return True

    def __ne__(self, other: CooldownState) -> Bool:
        return not (self == other)

    def step(mut self, event: CooldownEvent) -> Optional[UInt64]:
        """Transitions `self` on `event`. Returns the item capacity to shrink to, if any."""
        if event.kind == EV_REALLOCATED:
            self = CooldownState.active()
            return None
        if event.kind == EV_DEMAND:
            if self.kind == CD_READY:
                if event.demand_bytes > event.cur_bytes // 2:
                    self = CooldownState.active()
                    return None
                var pow = _checked_next_power_of_two(event.count)
                var base = pow.value() if pow else event.count
                var shrink_cap = max(base, self.target)
                var new_bytes = max(_saturating_mul(shrink_cap, event.stride), event.self_min_bytes)
                self = CooldownState.active()
                if new_bytes < event.cur_bytes:
                    return shrink_cap
                return None
            if event.demand_bytes > event.cur_bytes // 2:
                self = CooldownState.active()
            return None
        # EV_TRIM_TICK
        if not event.eligible:
            self = CooldownState.active()
            return None
        if self.kind == CD_ACTIVE:
            self = CooldownState.quiet(1)
            return None
        if self.kind == CD_QUIET:
            var next_streak = self.streak
            if next_streak < 255:
                next_streak += 1
            if next_streak >= COOLDOWN_SHRINK_TICKS:
                if event.has_live:
                    self = CooldownState.ready(event.cap)
                    return None
                self = CooldownState.active()
                return event.cap
            self = CooldownState.quiet(next_streak)
            return None
        # CD_READY
        if event.has_live:
            self = CooldownState.ready(event.cap)
            return None
        self = CooldownState.active()
        return event.cap


struct CooldownEvent(Copyable, ImplicitlyCopyable):
    """Inputs to `CooldownState.step`. Build with the static constructors.

    Demand: a frame requested `count` items (`demand_bytes`) against a buffer of `cur_bytes`.
    Reallocated: the buffer was allocated, grown or shrunk.
    TrimTick: `eligible` with target `cap` and `has_live` data, or not eligible."""
    var kind: UInt8
    var count: UInt64
    var demand_bytes: UInt64
    var cur_bytes: UInt64
    var self_min_bytes: UInt64
    var stride: UInt64
    var eligible: Bool
    var cap: UInt64
    var has_live: Bool

    def __init__(
        out self,
        kind: UInt8,
        count: UInt64,
        demand_bytes: UInt64,
        cur_bytes: UInt64,
        self_min_bytes: UInt64,
        stride: UInt64,
        eligible: Bool,
        cap: UInt64,
        has_live: Bool,
    ):
        self.kind = kind
        self.count = count
        self.demand_bytes = demand_bytes
        self.cur_bytes = cur_bytes
        self.self_min_bytes = self_min_bytes
        self.stride = stride
        self.eligible = eligible
        self.cap = cap
        self.has_live = has_live

    @staticmethod
    def demand(count: UInt64, demand_bytes: UInt64, cur_bytes: UInt64, self_min_bytes: UInt64, stride: UInt64) -> CooldownEvent:
        return CooldownEvent(EV_DEMAND, count, demand_bytes, cur_bytes, self_min_bytes, stride, False, 0, False)

    @staticmethod
    def reallocated() -> CooldownEvent:
        return CooldownEvent(EV_REALLOCATED, 0, 0, 0, 0, 0, False, 0, False)

    @staticmethod
    def trim_tick(eligible: Bool, cap: UInt64, has_live: Bool) -> CooldownEvent:
        """`eligible` is Rust `eligible_2x: Some((cap, has_live))`; false is `None`."""
        return CooldownEvent(EV_TRIM_TICK, 0, 0, 0, 0, 0, eligible, cap, has_live)


struct ShrinkPlan(Copyable, ImplicitlyCopyable):
    """Result of `shrink_plan`: `PLAN_NONE`, `PLAN_IMMEDIATE(cap)` or `PLAN_COOLDOWN(cap)`."""
    var kind: UInt8
    var cap: UInt64

    def __init__(out self, kind: UInt8, cap: UInt64):
        self.kind = kind
        self.cap = cap


def shrink_plan(
    cur_bytes: UInt64,
    used_bytes: UInt64,
    min_bytes: UInt64,
    self_min_bytes: UInt64,
    stride: UInt64,
) -> ShrinkPlan:
    """Rust `shrink_plan`. Immediate at >= 4x slack, cooldown at >= 2x, otherwise none."""
    if stride == 0:
        return ShrinkPlan(PLAN_NONE, 0)
    var floor = max(max(min_bytes, self_min_bytes), stride)
    if cur_bytes <= floor:
        return ShrinkPlan(PLAN_NONE, 0)
    var needed = max(used_bytes, floor)
    var pow = _checked_next_power_of_two(needed)
    var base = pow.value() if pow else needed
    var target_bytes = max(base, floor)
    var new_cap = _div_ceil(target_bytes, stride)
    var new_bytes = max(_saturating_mul(new_cap, stride), self_min_bytes)
    if new_bytes >= cur_bytes:
        return ShrinkPlan(PLAN_NONE, 0)
    var four = _checked_mul(needed, 4)
    if four and cur_bytes >= four.value():
        return ShrinkPlan(PLAN_IMMEDIATE, new_cap)
    var two = _checked_mul(target_bytes, 2)
    if two and cur_bytes >= two.value():
        return ShrinkPlan(PLAN_COOLDOWN, new_cap)
    return ShrinkPlan(PLAN_NONE, 0)


def next_growth_capacity(cur_cap: UInt64, count: UInt64, stride: UInt64) -> UInt64:
    """Next item capacity for `GrowBuffer.grow` when `count > cur_cap`.

    Power-of-two doubling below 512 KiB (and for cold jumps up to 1 MiB). At or above 512 KiB,
    1.5x geometric steps rounded to 256-item / 32 KiB multiples, capped at next_power_of_two."""
    if stride == 0 or count == 0:
        return count
    var pow_opt = _checked_next_power_of_two(count)
    if not pow_opt:
        return count
    var pow2 = pow_opt.value()
    var max_items = U64_MAX // stride
    if count >= max_items:
        return count
    var cap_ceiling = max(min(pow2, max_items), count)
    var cur_bytes = _saturating_mul(cur_cap, stride)
    var pow2_bytes = _saturating_mul(pow2, stride)

    if cur_bytes < GROW_GEOMETRIC_THRESHOLD_BYTES and pow2_bytes <= _saturating_mul(GROW_GEOMETRIC_THRESHOLD_BYTES, 2):
        return cap_ceiling

    var quantum = max(_div_ceil(GROW_MIN_BYTE_QUANTUM, stride), GROW_MIN_ITEM_QUANTUM)
    var q_aligned = _checked_next_multiple_of(quantum, GROW_MIN_ITEM_QUANTUM)
    quantum = q_aligned.value() if q_aligned else GROW_MIN_ITEM_QUANTUM

    if cur_bytes >= GROW_GEOMETRIC_THRESHOLD_BYTES:
        return max(min(_geometric_steps(cur_cap, count, quantum, cap_ceiling), cap_ceiling), count)
    return max(min(_cold_mid(pow2, count, quantum, cap_ceiling), cap_ceiling), count)


def _geometric_steps(cur_cap: UInt64, count: UInt64, quantum: UInt64, cap_ceiling: UInt64) -> UInt64:
    """At/above 512 KiB: repeat 1.5x steps (aligned up to `quantum`) until `count` is covered."""
    var cap = max(cur_cap, UInt64(1))
    while cap < count:
        var next_opt = _checked_add(cap, max(cap // 2, UInt64(1)))
        if not next_opt:
            return cap_ceiling
        var next = next_opt.value()
        var aligned_opt = _checked_next_multiple_of(next, quantum)
        if not aligned_opt:
            return cap_ceiling
        cap = max(aligned_opt.value(), next)
    return cap


def _cold_mid(pow2: UInt64, count: UInt64, quantum: UInt64, cap_ceiling: UInt64) -> UInt64:
    """Below 512 KiB: the 1.5x-of-half mid point when it covers `count`, else the ceiling."""
    var half = pow2 // 2
    var mid_base = _saturating_add(half, half // 2)
    var mid_opt = _checked_next_multiple_of(mid_base, quantum)
    var mid = mid_opt.value() if mid_opt else cap_ceiling
    if count <= mid:
        return mid
    return cap_ceiling


def _alloc_bytes(capacity: UInt64, stride: UInt64, min_bytes: UInt64) -> UInt64:
    """Size in bytes of a GrowBuffer allocation (Rust `alloc`)."""
    return max(_saturating_mul(capacity, stride), min_bytes)


struct GrowBuffer(Copyable, ImplicitlyCopyable):
    """Fixed-stride item buffer that grows to the next power of two when `ensure` sees a count
    past its capacity. `alloc_bytes` is the size-only stand-in for the Rust `rune_gpu::Buffer`."""
    var alloc_bytes: UInt64
    var stride: UInt64
    var min_bytes: UInt64
    var capacity: UInt64
    var cooldown: CooldownState

    def __init__(out self, initial_capacity: UInt64, stride: UInt64, min_bytes: UInt64):
        self.stride = stride
        self.min_bytes = min_bytes
        self.capacity = initial_capacity
        self.alloc_bytes = _alloc_bytes(initial_capacity, stride, min_bytes)
        self.cooldown = CooldownState.active()

    def ensure(mut self, count: UInt64) -> Bool:
        """Ensures room for `count` items, or completes a deferred 2x cooldown shrink.
        Returns true when the buffer was replaced."""
        if count > self.capacity:
            self._grow(count)
            return True
        if self.cooldown.kind != CD_ACTIVE:
            var demand_bytes = _saturating_mul(count, self.stride)
            var eff = self.cooldown.step(
                CooldownEvent.demand(count, demand_bytes, self.alloc_bytes, self.min_bytes, self.stride)
            )
            if eff:
                self._reallocate(eff.value())
                return True
        return False

    def ensure_or_recreate(mut self, count: UInt64, force_recreate: Bool) -> Bool:
        """Like `ensure`, but when `force_recreate` is true always reallocates."""
        if force_recreate:
            var grown = next_growth_capacity(self.capacity, count, self.stride)
            self._reallocate(max(self.capacity, grown))
            return True
        return self.ensure(count)

    def _grow(mut self, count: UInt64):
        self._reallocate(next_growth_capacity(self.capacity, count, self.stride))

    def _reallocate(mut self, new_cap: UInt64):
        self.capacity = new_cap
        self.alloc_bytes = _alloc_bytes(new_cap, self.stride, self.min_bytes)
        _ = self.cooldown.step(CooldownEvent.reallocated())

    def shrink_if_oversized(mut self, used_bytes: UInt64, min_bytes: UInt64) -> Bool:
        """Recreates the buffer at a smaller power-of-two size when slack is at least 4x
        (immediate), or at least 2x for COOLDOWN_SHRINK_TICKS quiet trim ticks (deferred into
        CD_READY while live data is present). Returns true when the buffer was replaced."""
        var plan = shrink_plan(self.alloc_bytes, used_bytes, min_bytes, self.min_bytes, self.stride)
        if plan.kind == PLAN_IMMEDIATE:
            self._reallocate(plan.cap)
            return True
        if plan.kind == PLAN_COOLDOWN:
            var eff = self.cooldown.step(CooldownEvent.trim_tick(True, plan.cap, used_bytes > 0))
            if not eff:
                return False
            self._reallocate(eff.value())
            return True
        _ = self.cooldown.step(CooldownEvent.trim_tick(False, 0, False))
        return False


def padded_row_bytes(width: UInt32, bytes_per_pixel: UInt32) -> UInt32:
    """Row stride in bytes for a texture copy, rounded up to COPY_BYTES_PER_ROW_ALIGNMENT.
    Saturates to the largest aligned u32."""
    var align = COPY_BYTES_PER_ROW_ALIGNMENT
    var raw = UInt64(width) * UInt64(bytes_per_pixel)
    var padded = _div_ceil(raw, align) * align
    var max_aligned = U32_MAX // align * align
    if padded > max_aligned:
        return UInt32(max_aligned)
    return UInt32(padded)


def _unpad_row_count(n: Int, row_bytes: Int, height: UInt32, padded_row: UInt32) -> Int:
    """Number of whole rows `try_unpad_rows` copies out of `n` bytes."""
    if row_bytes == 0 or height == 0 or n < row_bytes:
        return 0
    if padded_row == 0:
        return Int(height)
    return min((n - row_bytes) // Int(padded_row) + 1, Int(height))


def try_unpad_rows(data: List[UInt8], row_bytes: Int, height: UInt32, padded_row: UInt32) -> Optional[List[UInt8]]:
    """Copies `height` tightly packed rows of `row_bytes` out of rows `padded_row` bytes apart.
    Stops at the first row `data` does not hold whole. None on overflow."""
    var n = len(data)
    var rows = _unpad_row_count(n, row_bytes, height, padded_row)
    var cap_opt = _checked_mul(UInt64(rows), UInt64(row_bytes))
    if not cap_opt:
        return None
    var out = List[UInt8]()
    for y in range(rows):
        var start = y * Int(padded_row)
        var end = start + row_bytes
        if end > n:
            break
        for i in range(start, end):
            out.append(data[i])
    return out^


def unpad_rows(data: List[UInt8], row_bytes: Int, height: UInt32, padded_row: UInt32) raises -> List[UInt8]:
    """Like `try_unpad_rows`; raises where Rust panics."""
    var r = try_unpad_rows(data, row_bytes, height, padded_row)
    if not r:
        raise Error("failed to allocate unpadded row buffer")
    return r.value().copy()


struct Readback(Copyable, ImplicitlyCopyable):
    """Reusable readback buffer sized for a 2D texture. `size` is the size-only stand-in for the
    `COPY_DST | MAP_READ` buffer (`padded_row * height` bytes)."""
    var width: UInt32
    var height: UInt32
    var bytes_per_pixel: UInt32
    var padded_row: UInt32
    var size: UInt64

    def __init__(out self, width: UInt32, height: UInt32, bytes_per_pixel: UInt32, padded_row: UInt32):
        self.width = width
        self.height = height
        self.bytes_per_pixel = bytes_per_pixel
        self.padded_row = padded_row
        self.size = UInt64(padded_row) * UInt64(height)

    @staticmethod
    def new(width: UInt32, height: UInt32, bytes_per_pixel: UInt32) -> Readback:
        return Readback(width, height, bytes_per_pixel, padded_row_bytes(width, bytes_per_pixel))

    def row_bytes(self) -> UInt64:
        """Tightly packed row size in bytes. Cannot overflow: u32 * u32 fits in u64."""
        return UInt64(self.width) * UInt64(self.bytes_per_pixel)
