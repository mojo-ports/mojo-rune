# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked/slab.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Generational slot allocator for `Tracked` cells (single-threaded port).

Upstream keeps this state in process globals (atomics, a `Mutex` heap, thread-local free lists).
Mojo 1.3 has no globals and no threads, so the state lives in `SlabState`, which `TrackedState`
(tracked/mod.mojo) owns and passes explicitly. Thread rule: one thread only, so the owner tag is
fixed at `THREAD_TAG` and the cross-thread branches of upstream are kept but not reachable; the
global epoch still advances on those branches. Layout rule: `size_of::<SlotMeta>() == 16` is checked
as `SLOT_META_BYTES`; `Vec` capacities of the free heap are modelled (`FreeHeap.cap`) with Rust's
growth and `shrink_to` rules, because `tracked_slab_bytes` and the shrink test read them.

`panic_exhausted` is ported as `abort()` (Rust panics; Mojo 1.3 has no unwinding). The id path is
tested through `rune_thread.isolate.run_isolated`; the slot path (2^32 slots) is not reachable in tests.
"""

from std.os import abort

# High bit set on the version once the owning `Tracked` drops (dead recorded snapshots too).
comptime DEAD: UInt64 = 0x8000000000000000
# Even generation at which a slot is retired instead of recycled (`u32::MAX - 1`).
comptime RETIRED_GEN: UInt32 = 0xFFFFFFFE
# Bucket 0 holds 256 slots, bucket b holds 256 << b; 25 buckets cover 0..=u32::MAX.
comptime FIRST_BUCKET_SHIFT: UInt32 = 8
comptime FIRST_BUCKET_LEN: Int = 256
comptime BUCKET_COUNT: Int = 25
comptime LOCAL_FREE_CAP: Int = 64
comptime LOCAL_FREE_FLUSH: Int = 32
comptime SLOT_POOL_SHRINK_MIN_CAP: Int = 4096
# The one thread's tag (upstream hands out tags from 1; `0` means shared).
comptime THREAD_TAG: UInt32 = 1
# `size_of::<SlotMeta>()` upstream (layout rule).
comptime SLOT_META_BYTES: Int = 16
# `size_of::<Reverse<u32>>()` upstream.
comptime FREE_ENTRY_BYTES: Int = 4


def next_dead_generation(live_gen: UInt32) -> Tuple[UInt32, Bool]:
    """Generation a dropped cell takes, and whether its slot is recycled (not retired)."""
    var dead = live_gen
    if live_gen != 0xFFFFFFFF:
        dead = live_gen + 1
    if dead >= RETIRED_GEN:
        return (RETIRED_GEN, False)
    return (dead, True)


def bucket_of(slot: UInt32) -> Tuple[Int, Int]:
    """(bucket, offset) of a slot in the power-of-two bucket geometry."""
    var shifted = UInt64(slot) + UInt64(FIRST_BUCKET_LEN)
    var msb = 63
    while (shifted >> UInt64(msb)) == 0:
        msb -= 1
    var bucket = msb - Int(FIRST_BUCKET_SHIFT)
    var offset = shifted - (UInt64(1) << UInt64(msb))
    return (bucket, Int(offset))


struct CellKey(Copyable, ImplicitlyCopyable, Equatable):
    """Cell identity: reusable `slot` plus a monotonic per-slot `generation`."""

    var slot: UInt32
    var generation: UInt32

    def __init__(out self, slot: UInt32, generation: UInt32):
        self.slot = slot
        self.generation = generation

    def pack(self) -> UInt64:
        return (UInt64(self.slot) << 32) | UInt64(self.generation)

    @staticmethod
    def unpack(packed: UInt64) -> CellKey:
        return CellKey(UInt32(packed >> 32), UInt32(packed & 0xFFFFFFFF))

    def __eq__(self, other: CellKey) -> Bool:
        return self.slot == other.slot and self.generation == other.generation

    def __ne__(self, other: CellKey) -> Bool:
        return not (self == other)

    def __lt__(self, other: CellKey) -> Bool:
        if self.slot != other.slot:
            return self.slot < other.slot
        return self.generation < other.generation


struct SlotMeta(Copyable, ImplicitlyCopyable):
    """Per-slot generation, owner tag and version (upstream `SlotMeta`)."""

    var generation: UInt32
    var owner_tag: UInt32
    var version: UInt64

    def __init__(out self):
        self.generation = 0
        self.owner_tag = 0
        self.version = 0


struct FreeHeap(Movable):
    """Min-heap of free slot ids (`BinaryHeap<Reverse<u32>>`) with a modelled `Vec` capacity."""

    var items: List[UInt32]
    var cap: Int

    def __init__(out self, cap: Int = 0):
        self.items = List[UInt32]()
        self.cap = cap

    def len(self) -> Int:
        return len(self.items)

    def push(mut self, value: UInt32):
        var n = len(self.items)
        if n == self.cap:
            var grown = self.cap * 2
            if grown < n + 1:
                grown = n + 1
            if grown < 4:
                grown = 4
            self.cap = grown
        self.items.append(value)
        var i = n
        while i > 0:
            var parent = (i - 1) // 2
            if self.items[i] >= self.items[parent]:
                break
            var tmp = self.items[i]
            self.items[i] = self.items[parent]
            self.items[parent] = tmp
            i = parent

    def pop(mut self) -> Optional[UInt32]:
        var n = len(self.items)
        if n == 0:
            return None
        var top = self.items[0]
        var last = self.items.pop()
        n -= 1
        if n > 0:
            self.items[0] = last
            var i = 0
            while True:
                var l = 2 * i + 1
                if l >= n:
                    break
                var r = l + 1
                var m = l
                if r < n and self.items[r] < self.items[l]:
                    m = r
                if self.items[m] >= self.items[i]:
                    break
                var tmp = self.items[i]
                self.items[i] = self.items[m]
                self.items[m] = tmp
                i = m
        return top

    def shrink_to(mut self, min_cap: Int):
        """`Vec::shrink_to`: capacity becomes max(len, min_cap) when it is above min_cap."""
        if self.cap > min_cap:
            var n = len(self.items)
            self.cap = n if n > min_cap else min_cap


def maybe_shrink_free(mut free: FreeHeap):
    """4x/2x hysteresis shrink of the free heap (upstream `maybe_shrink_free`)."""
    var cap = free.cap
    var n = len(free.items)
    if cap >= SLOT_POOL_SHRINK_MIN_CAP and n * 4 <= cap:
        var target = n * 2
        if target < SLOT_POOL_SHRINK_MIN_CAP // 2:
            target = SLOT_POOL_SHRINK_MIN_CAP // 2
        free.shrink_to(target)


struct SlabState(Movable):
    """The slot table, free pool, per-thread free cache and id counter (upstream statics)."""

    var metas: List[SlotMeta]
    var pool_next: UInt64
    var pool_free: FreeHeap
    var local_free: List[UInt32]
    var global_epoch: UInt64
    var next_id: UInt64

    def __init__(out self):
        self.metas = List[SlotMeta]()
        self.pool_next = 0
        self.pool_free = FreeHeap()
        self.local_free = List[UInt32]()
        self.global_epoch = 0
        self.next_id = 0

    def ensure_slot_meta(mut self, slot: UInt32):
        """Allocates the whole bucket that holds `slot` (buckets are allocated in order)."""
        var bo = bucket_of(slot)
        var bucket = bo[0]
        var shift = Int(FIRST_BUCKET_SHIFT) + bucket
        var full = 1 << shift
        var bucket_start = full - FIRST_BUCKET_LEN
        var end = bucket_start + full
        if end > len(self.metas):
            while len(self.metas) < end:
                self.metas.append(SlotMeta())

    def get_meta(self, slot: UInt32) -> Optional[Int]:
        """Index of the slot's meta in `metas` (the table is a prefix of allocated buckets)."""
        if Int(slot) < len(self.metas):
            return Int(slot)
        return None

    def alloc_slot_global(mut self) -> UInt32:
        var popped = self.pool_free.pop()
        if popped:
            return popped.value()
        var slot = UInt32(self.pool_next)
        self.pool_next += 1
        return slot

    def return_to_global(mut self, slot: UInt32):
        self.pool_free.push(slot)

    def alloc_id(mut self) -> UInt64:
        # Rust `try_update(.., checked_add(1))`: on u64::MAX the counter is left unchanged and the
        # call panics instead of wrapping to 0.
        var id = self.next_id
        if id == UInt64.max:
            abort("Tracked cell id space exhausted")
        self.next_id = id + 1
        return id

    def current_thread_tag(self) -> UInt32:
        return THREAD_TAG

    def alloc_cell(mut self) -> CellKey:
        var slot: UInt32
        if len(self.local_free) > 0:
            slot = self.local_free.pop()
        else:
            slot = self.alloc_slot_global()
        self.ensure_slot_meta(slot)
        var idx = Int(slot)
        var prev = self.metas[idx].generation
        self.metas[idx].version = 0
        self.metas[idx].owner_tag = self.current_thread_tag()
        var generation = prev + 1
        self.metas[idx].generation = generation
        return CellKey(slot, generation)

    def bump_cell(mut self, key: CellKey) -> Bool:
        """Bumps the version; true when the cell stayed thread-exclusive (local epoch only)."""
        var caller = self.current_thread_tag()
        var local_only = False
        var found = self.get_meta(key.slot)
        if found:
            var idx = found.value()
            var prev = self.metas[idx].version
            var nxt = prev + 1
            self.metas[idx].version = nxt
            if (nxt & DEAD) != 0:
                self.metas[idx].version = self.metas[idx].version & ~DEAD
            local_only = caller != 0 and self.metas[idx].owner_tag == caller
        if not local_only:
            self.global_epoch += 1
        return local_only

    def free_cell(mut self, key: CellKey) -> Bool:
        """Marks `key` dropped, recycles its slot unless retired; true when local-only."""
        var dn = next_dead_generation(key.generation)
        var dead_gen = dn[0]
        var recycle = dn[1]
        var caller = self.current_thread_tag()
        var local_only = False
        var found = self.get_meta(key.slot)
        if found:
            var idx = found.value()
            var next_version = (self.metas[idx].version + 1) & ~DEAD
            self.metas[idx].version = next_version | DEAD
            self.metas[idx].generation = dead_gen
            local_only = caller != 0 and self.metas[idx].owner_tag == caller
        if not local_only:
            self.global_epoch += 1
        if recycle:
            self.local_free.append(key.slot)
            if len(self.local_free) > LOCAL_FREE_CAP:
                var kept = List[UInt32]()
                for i in range(len(self.local_free)):
                    if i < LOCAL_FREE_FLUSH:
                        self.return_to_global(self.local_free[i])
                    else:
                        kept.append(self.local_free[i])
                self.local_free = kept^
        return local_only

    def read_live_version(self, key: CellKey) -> UInt64:
        var found = self.get_meta(key.slot)
        if not found:
            return 0
        return self.metas[found.value()].version & ~DEAD

    def read_token_version(self, key: CellKey) -> UInt64:
        var found = self.get_meta(key.slot)
        if not found:
            return 0xFFFFFFFFFFFFFFFF
        var idx = found.value()
        var dn = next_dead_generation(key.generation)
        var dead_gen = dn[0]
        for _ in range(2):
            var g1 = self.metas[idx].generation
            var raw = self.metas[idx].version
            var g2 = self.metas[idx].generation
            if g1 == key.generation and g2 == key.generation:
                return raw & ~DEAD
            if g1 == dead_gen and g2 == dead_gen and (raw & DEAD) != 0:
                return raw & ~DEAD
            if g2 > dead_gen:
                return 0xFFFFFFFFFFFFFFFF
        return 0xFFFFFFFFFFFFFFFF

    def snapshot_version(mut self, key: CellKey) -> UInt64:
        var found = self.get_meta(key.slot)
        if not found:
            return 0xFFFFFFFFFFFFFFFF
        var idx = found.value()
        var reader = self.current_thread_tag()
        var owner = self.metas[idx].owner_tag
        if owner != 0 and reader != 0 and owner == reader:
            var g1 = self.metas[idx].generation
            var raw = self.metas[idx].version
            var g2 = self.metas[idx].generation
            if g1 == key.generation and g2 == key.generation and (raw & DEAD) == 0:
                return raw
            return self.read_token_version(key) | DEAD
        if owner != 0:
            # First cross-thread read of this generation: upstream clears owner_tag here.
            if self.metas[idx].owner_tag == owner:
                self.metas[idx].owner_tag = 0
        var g1 = self.metas[idx].generation
        var raw = self.metas[idx].version
        var g2 = self.metas[idx].generation
        if g1 == key.generation and g2 == key.generation and (raw & DEAD) == 0:
            return raw
        return self.read_token_version(key) | DEAD

    def entry_holds(self, key: CellKey, recorded: UInt64) -> Bool:
        if (recorded & DEAD) != 0 or (key.generation & 1) == 0:
            return False
        var found = self.get_meta(key.slot)
        if not found:
            return False
        var idx = found.value()
        var g1 = self.metas[idx].generation
        if g1 != key.generation:
            return False
        var raw = self.metas[idx].version
        var g2 = self.metas[idx].generation
        return g2 == key.generation and raw == recorded

    def shrink_tracked_slab(mut self):
        maybe_shrink_free(self.pool_free)

    def tracked_slab_bytes(self) -> Int:
        return len(self.metas) * SLOT_META_BYTES + self.pool_free.cap * FREE_ENTRY_BYTES

    def allocated_slot_buckets(self) -> Int:
        var count = 0
        var start = 0
        var bucket_len = FIRST_BUCKET_LEN
        while start < len(self.metas) and count < BUCKET_COUNT:
            count += 1
            start += bucket_len
            bucket_len *= 2
        return count
