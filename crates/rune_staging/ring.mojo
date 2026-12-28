# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/ring.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deviations (single-threaded port, no GPU in this slice):
# - The lib.rs constants that ring.rs imports (CHUNK, KEEP_CHUNKS, KEEP_BYTES, KEEP_CHUNK_MAX,
#   IDLE_KEEP_CHUNKS, IDLE_KEEP_BYTES) are defined here so ring does not import lib (lib imports
#   ring: a cycle). lib.mojo must re-export them, not redefine them.
# - `Chunk` holds only what the ring and trim logic reads: the buffer size (`buffer.size()` in Rust is
#   `size` here), the `recyclable` flag, and `used` (Rust `Chunk::used`, added in slice 2). The
#   rune_gpu::Buffer handle and the mapped view are not ported yet.
# - `rune_core::sort::small_sort_unstable_by` becomes a stable insertion sort with the same
#   ascending order. Only sizes are compared on free lists, so the order of equal sizes is
#   the only difference, and equal-size chunks are interchangeable for every result here.
# - Rust `Option<Effect>` is `Optional[Effect]`; Rust `Vec` is `List`.
"""Explicit state machine for normal active staging ring retention hysteresis.

During burst uploads (`> ACTIVE_SMALL_FLUSH_BYTES` per flush), the normal ring retains up to
`KEEP_BYTES` (2 MiB) across `KEEP_CHUNKS` (8) chunks so recurring 1-2 MiB uploads allocate
nothing. After `ACTIVE_SMALL_FLUSHES` (600) consecutive small flushes (`<= 512 KiB` staged per
flush), or on an explicit trim, retention tightens to `ACTIVE_SMALL_KEEP_BYTES` (1.5 MiB).
"""

# lib.rs constants (see deviations above).
comptime CHUNK: UInt64 = 128 * 1024
comptime KEEP_CHUNKS: Int = 8
comptime KEEP_BYTES: UInt64 = 2 << 20
comptime KEEP_CHUNK_MAX: UInt64 = KEEP_BYTES
comptime IDLE_KEEP_CHUNKS: Int = 1
comptime IDLE_KEEP_BYTES: UInt64 = CHUNK

comptime SMALL_ACTIVE_CHUNK_MAX: UInt64 = 512 << 10
comptime ACTIVE_SMALL_FLUSH_BYTES: UInt64 = SMALL_ACTIVE_CHUNK_MAX
comptime ACTIVE_SMALL_FLUSHES: UInt32 = 600
comptime ACTIVE_SMALL_KEEP_BYTES: UInt64 = 3 * SMALL_ACTIVE_CHUNK_MAX
comptime CONSOLIDATE_MIN_CHUNK_BYTES: UInt64 = SMALL_ACTIVE_CHUNK_MAX


struct Chunk(Copyable, ImplicitlyCopyable):
    """A free or active staging chunk, reduced to what the ring and trim logic reads.

    `used` is the bytes written into the chunk so far (Rust `Chunk::used`); it is reset to 0
    when a chunk returns to the free lists."""
    var size: UInt64
    var recyclable: Bool
    var used: UInt64

    def __init__(out self, size: UInt64, recyclable: Bool):
        self.size = size
        self.recyclable = recyclable
        self.used = 0

    @staticmethod
    def dummy(size: UInt64) -> Chunk:
        return Chunk(size, True)


union State(Copyable, ImplicitlyCopyable):
    """Active retention mode of the normal staging ring."""
    case Burst()
    case QuietCounting(UInt32)
    case SmallActive()

    def keep_bytes(self) -> UInt64:
        match self:
            case State.Burst():
                return KEEP_BYTES
            case State.QuietCounting(_):
                return KEEP_BYTES
            case State.SmallActive():
                return ACTIVE_SMALL_KEEP_BYTES

    def keep_chunk_max(self) -> UInt64:
        match self:
            case State.Burst():
                return KEEP_CHUNK_MAX
            case State.QuietCounting(_):
                return KEEP_CHUNK_MAX
            case State.SmallActive():
                return SMALL_ACTIVE_CHUNK_MAX

    def prefer_smallest(self) -> Bool:
        match self:
            case State.SmallActive():
                return True
            case _:
                return False


union Event(Copyable, ImplicitlyCopyable):
    """Inputs to the normal-ring state machine."""
    case LargeWrite()
    case Flush(UInt64)
    case TrimAll()
    case SoftTrim()


enum Effect(Copyable, ImplicitlyCopyable, Equatable):
    """Side effects the caller applies after a transition."""
    case TrimToSmallActive
    case InvalidateAboveIdle


def step(mut state: State, event: Event) -> Optional[Effect]:
    """Pure transition function for normal active staging ring retention."""
    match event:
        case Event.LargeWrite():
            state = State.Burst()
            return None
        case Event.TrimAll():
            state = State.SmallActive()
            return Effect.InvalidateAboveIdle
        case Event.SoftTrim():
            state = State.SmallActive()
            return Effect.InvalidateAboveIdle
        case Event.Flush(uploaded_bytes):
            if uploaded_bytes > ACTIVE_SMALL_FLUSH_BYTES:
                state = State.Burst()
                return None
    match state:
        case State.Burst():
            state = State.QuietCounting(1)
            return None
        case State.QuietCounting(small_flushes):
            var next = small_flushes + 1
            if next >= ACTIVE_SMALL_FLUSHES:
                state = State.SmallActive()
                return Effect.TrimToSmallActive
            state = State.QuietCounting(next)
            return None
        case State.SmallActive():
            return None


def _swap_remove(mut v: List[Chunk], i: Int) -> Chunk:
    """Rust `Vec::swap_remove`: removes index `i`, moving the last element into its place."""
    var last = v.pop()
    if i == len(v):
        return last
    var out = v[i]
    v[i] = last
    return out


def _sort_by_size(mut v: List[Chunk]):
    """Stable ascending insertion sort by `size` (see deviations)."""
    for i in range(1, len(v)):
        var cur = v[i]
        var j = i
        while j > 0 and v[j - 1].size > cur.size:
            v[j] = v[j - 1]
            j -= 1
        v[j] = cur


def _same_effect(a: Optional[Effect], b: Optional[Effect]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    return a.value() == b.value()


def consolidate_small_chunks(mut free: List[Chunk], mut retired: List[Chunk], max_small: Int) -> Int:
    """Evicts excess stepping-stone free chunks strictly smaller than CONSOLIDATE_MIN_CHUNK_BYTES
    into `retired`, keeping at most `max_small` (0 or 1) smallest companion chunk."""
    var has_keep = False
    var keep_idx = 0
    if max_small > 0:
        # Rust min_by_key: first minimum among chunks below the consolidate threshold.
        for i in range(len(free)):
            if free[i].size < CONSOLIDATE_MIN_CHUNK_BYTES:
                if not has_keep or free[i].size < free[keep_idx].size:
                    keep_idx = i
                    has_keep = True
    var evicted = 0
    var i = len(free)
    while i > 0:
        i -= 1
        if free[i].size < CONSOLIDATE_MIN_CHUNK_BYTES and not (has_keep and i == keep_idx):
            retired.append(_swap_remove(free, i))
            evicted += 1
    return evicted


def _min_index(free: List[Chunk]) -> Int:
    """Rust min_by_key over indices: first minimum, 0 when empty."""
    var best = 0
    for i in range(1, len(free)):
        if free[i].size < free[best].size:
            best = i
    return best


def insert_free(mut free: List[Chunk], var chunk: Chunk, state: State, mut retired: List[Chunk]):
    """Inserts a returned normal chunk into `free`, enforcing KEEP_CHUNKS, the state's chunk
    cap, and the state's byte ceiling."""
    var size = chunk.size
    var keep_bytes = state.keep_bytes()
    if size > state.keep_chunk_max() or size > keep_bytes:
        retired.append(chunk)
        return
    if size >= CONSOLIDATE_MIN_CHUNK_BYTES:
        var has_large = False
        for c in free:
            if c.size >= CONSOLIDATE_MIN_CHUNK_BYTES:
                has_large = True
        _ = consolidate_small_chunks(free, retired, 0 if has_large else 1)
    var kept: UInt64 = 0
    for c in free:
        kept += c.size
    var full = len(free) >= KEEP_CHUNKS or kept + size > keep_bytes
    if full:
        var all_same = True
        for c in free:
            if c.size != size:
                all_same = False
        if all_same:
            retired.append(chunk)
            return
    var prefer_smallest = state.prefer_smallest()
    while len(free) > 0 and (len(free) >= KEEP_CHUNKS or kept + size > keep_bytes):
        var evict = _min_index(free)
        if prefer_smallest:
            # Rust max_by_key: last maximum.
            var max_idx = 0
            for i in range(len(free)):
                if free[i].size >= free[max_idx].size:
                    max_idx = i
            if free[max_idx].size > size:
                evict = max_idx
        var dead = _swap_remove(free, evict)
        kept -= dead.size
        retired.append(dead)
    if len(free) < KEEP_CHUNKS and kept + size <= keep_bytes:
        free.append(chunk)
    else:
        retired.append(chunk)


def trim_free(mut free: List[Chunk], max_chunks: Int, max_bytes: UInt64, mut retired: List[Chunk]):
    """Trims `free` to at most `max_chunks` chunks and `max_bytes` bytes, keeping the smallest."""
    var total: UInt64 = 0
    for c in free:
        total += c.size
    if len(free) <= max_chunks and total <= max_bytes:
        return
    _sort_by_size(free)
    var kept_bytes: UInt64 = 0
    var keep_len = 0
    for c in free:
        if keep_len >= max_chunks or kept_bytes + c.size > max_bytes:
            break
        kept_bytes += c.size
        keep_len += 1
    for j in range(keep_len, len(free)):
        retired.append(free[j])
    free.shrink(keep_len)


@fieldwise_init
struct _Order(Copyable, ImplicitlyCopyable):
    """Active candidate ordering key: (size, index), compared lexicographically."""
    var size: UInt64
    var idx: Int

    def lt(self, other: _Order) -> Bool:
        if self.size != other.size:
            return self.size < other.size
        return self.idx < other.idx


def trim_active_free(
    mut free: List[Chunk],
    mut active: List[Chunk],
    keep_bytes: UInt64,
    keep_chunk_max: UInt64,
    mut retired: List[Chunk],
):
    """Trims `free` and marks losing `active` chunks non-recyclable so the retained set fits
    within KEEP_CHUNKS / keep_bytes with every kept chunk <= keep_chunk_max."""
    _sort_by_size(free)
    var active_order = List[_Order]()
    for i in range(len(active)):
        var size = active[i].size
        if not active[i].recyclable or size > KEEP_CHUNK_MAX:
            continue
        if size <= keep_chunk_max and size <= keep_bytes:
            active_order.append(_Order(size, i))
        else:
            active[i].recyclable = False
    # Insertion sort on (size, idx).
    for i in range(1, len(active_order)):
        var cur = active_order[i]
        var j = i
        while j > 0 and cur.lt(active_order[j - 1]):
            active_order[j] = active_order[j - 1]
            j -= 1
        active_order[j] = cur

    var fi = 0
    var ai = 0
    var kept_chunks = 0
    var kept_bytes: UInt64 = 0
    while kept_chunks < KEEP_CHUNKS and (fi < len(free) or ai < len(active_order)):
        if fi >= len(free) and ai >= len(active_order):
            break
        var take_active: Bool
        if fi >= len(free):
            take_active = True
        elif ai >= len(active_order):
            take_active = False
        else:
            take_active = active_order[ai].size <= free[fi].size
        if take_active:
            var asize = active_order[ai].size
            if kept_bytes + asize > keep_bytes:
                break
            kept_chunks += 1
            kept_bytes += asize
            ai += 1
        else:
            var fsize = free[fi].size
            if fsize > keep_chunk_max or kept_bytes + fsize > keep_bytes:
                break
            kept_chunks += 1
            kept_bytes += fsize
            fi += 1
    for j in range(fi, len(free)):
        retired.append(free[j])
    free.shrink(fi)
    for k in range(ai, len(active_order)):
        active[active_order[k].idx].recyclable = False
