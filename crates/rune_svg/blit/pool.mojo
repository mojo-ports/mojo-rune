# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/mod.rs (ScratchPools,
# BlitPoolsGuard, release hooks). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-thread blit scratch pool with capacity caps, re-entry fallback and rest/trim hooks.

The upstream `thread_local!` slot is modelled with `rune_thread.ThreadKey`: one boxed
`BlitTls` per thread, created empty on first use. `BlitPoolsGuard.acquire` takes the parked
`BlitPools` out of the slot (or builds a fresh one when the slot is empty, which is the
re-entry case), and drop parks it back unless a rest or trim hook ran while it was checked out.

Deviations from Rust:
- The hook lists live in a `RestHooks` value owned by the host, not in thread-locals. Call
  `register_blit_pool_hooks(hooks)` once per host; hooks dedupe by name.
- There is no `RefCell` borrow state, so the "borrow held elsewhere" fallback is not modelled.
- `clear_and_cap` keeps `grad_lut` untouched (the port's `GradientLut` is a value, not a pointer).
- `scratch_heap_bytes` counts list capacities of the `Scratch` buffers it owns; the stroker's
  and dash's internal buffers are cleared but not counted.
- The thread key is a process global (`Global`): touch it on the main thread before workers start
  (rune_thread rule G1).
"""

from std.sys import size_of

from rune_core.rest_hooks import RestHooks
from rune_svg.aaa.flatten import FlatSeg
from rune_svg.aaa.raster import Scratch
from rune_svg.blit.paint import BlitPools
from rune_svg.geom import Point
from rune_svg.path_data import PathBuf, PathBuilder
from rune_thread.global_state import Global
from rune_thread.key import ThreadKey

comptime MAX_POOLED_SCRATCH_BYTES: Int = 256 * 1024
comptime MAX_POOLED_PATH_CAP: Int = 4096
comptime MAX_POOLED_DASH_INTERVALS: Int = 1024


struct BlitTls(Movable):
    """One thread's slot: the parked pools (None while checked out or never filled) and the rest epoch."""

    var pools: Optional[BlitPools]
    var rest_gen: Int

    def __init__(out self):
        self.pools = None
        self.rest_gen = 0

    def __init__(out self, *, deinit move: Self):
        self.pools = move.pools^
        self.rest_gen = move.rest_gen


struct _KeyHolder(Defaultable, Movable):
    var key: Optional[ThreadKey[BlitTls]]

    def __init__(out self):
        try:
            self.key = ThreadKey[BlitTls]()
        except:
            self.key = None

    def __init__(out self, *, deinit move: Self):
        self.key = move.key^


comptime _Keys = Global["rune_svg.blit.pool", _KeyHolder]


def _slot() raises -> Pointer[BlitTls, MutUntrackedOrigin]:
    """The calling thread's slot, created empty on first use."""
    var holder = _Keys.get()
    if not holder[].key:
        raise Error("blit pool: pthread key unavailable")
    var k = Pointer(to=holder[].key.value())
    if not k[].is_set():
        k[].set(BlitTls())
    return k[].get().value()


def _path_cap(max_bytes: Int) -> Int:
    return min(max_bytes // 16, MAX_POOLED_PATH_CAP)


def _cap_path(mut p: PathBuf, path_cap: Int):
    if p.verbs.capacity() > path_cap or p.points.capacity() > path_cap or p.weights.capacity() > path_cap:
        p = PathBuf()
    else:
        p.verbs.clear()
        p.points.clear()
        p.weights.clear()


def _cap_builder(mut b: PathBuilder, path_cap: Int):
    if b.verbs.capacity() > path_cap or b.points.capacity() > path_cap or b.weights.capacity() > path_cap:
        b = PathBuilder()
    else:
        b.clear()


def scratch_heap_bytes(s: Scratch) -> Int:
    """Bytes held by the list capacities of `Scratch` (segments, masks, dash intervals and path buffers)."""
    var n = s.segments.capacity() * size_of[FlatSeg]()
    n += s.aux_segments.capacity() * size_of[FlatSeg]()
    n += s.aux_mask.capacity()
    n += s.dash_intervals.capacity() * size_of[Float32]()
    n += s.path.verbs.capacity() * size_of[Int]() + s.path.points.capacity() * size_of[Point]()
    n += s.dashed.verbs.capacity() * size_of[Int]() + s.dashed.points.capacity() * size_of[Point]()
    n += s.stroked.verbs.capacity() * size_of[Int]() + s.stroked.points.capacity() * size_of[Point]()
    return n


def clear_and_cap(mut pools: BlitPools, max_bytes: Int):
    """Clears pooled lengths and releases buffers larger than the caps (Rust `ScratchPools::clear_and_cap`)."""
    pools.scratch.clear()
    if scratch_heap_bytes(pools.scratch) > max_bytes:
        pools.scratch = Scratch()
    var path_cap = _path_cap(max_bytes)
    _cap_path(pools.dev_path, path_cap)
    _cap_path(pools.stroke_out, path_cap)
    _cap_path(pools.dashed_out, path_cap)
    _cap_builder(pools.path_builder, path_cap)
    pools.stroker.clear_scratch()
    pools.dash_scratch.clear()
    var dash_cap = min(max_bytes // size_of[Float32](), MAX_POOLED_DASH_INTERVALS)
    if pools.dash_intervals.capacity() > dash_cap:
        pools.dash_intervals = List[Float32]()
    else:
        pools.dash_intervals.clear()
    if pools.mask_buf.capacity() > max_bytes:
        pools.mask_buf = List[UInt8]()
    else:
        pools.mask_buf.clear()


struct BlitPoolsGuard(Movable):
    """Checkout guard for the calling thread's pooled `BlitPools` (Rust `BlitPoolsGuard`).

    Drop parks the pools back into the slot, capped, unless the rest epoch moved while checked out.
    """

    var pools: BlitPools
    var rest_gen: Int

    def __init__(out self, var pools: BlitPools, rest_gen: Int):
        self.pools = pools^
        self.rest_gen = rest_gen

    def __init__(out self, *, deinit move: Self):
        self.pools = move.pools^
        self.rest_gen = move.rest_gen

    @staticmethod
    def acquire() raises -> BlitPoolsGuard:
        var slot = _slot()
        var gen = slot[].rest_gen
        if slot[].pools:
            var taken = slot[].pools.take()
            return BlitPoolsGuard(taken^, gen)
        return BlitPoolsGuard(BlitPools(), gen)

    def __deinit__(deinit self):
        var gen = self.rest_gen
        var pools = self.pools^
        try:
            var slot = _slot()
            if slot[].rest_gen == gen:
                clear_and_cap(pools, MAX_POOLED_SCRATCH_BYTES)
                slot[].pools = Optional[BlitPools](pools^)
        except:
            pass


def _release_hook():
    """Rest and trim hook: bump the epoch and drop the parked pools (a checked-out guard will not park)."""
    try:
        var slot = _slot()
        slot[].rest_gen += 1
        slot[].pools = None
    except:
        pass


def register_blit_pool_hooks(mut hooks: RestHooks):
    """Registers the pool release on both the thread rest and thread trim lists (deduped by name)."""
    hooks.register_thread_rest_hook("rune_svg.blit.pool", _release_hook)
    hooks.register_thread_trim_hook("rune_svg.blit.pool", _release_hook)


def blit_pools_present() raises -> Bool:
    """True when the calling thread has a parked pool."""
    var slot = _slot()
    return Bool(slot[].pools)


def blit_pools_reset() raises:
    """Drops the calling thread's parked pool (the next acquire builds a fresh one)."""
    var slot = _slot()
    slot[].pools = None


def blit_pool_rest_gen() raises -> Int:
    """The calling thread's rest epoch (bumped by every release hook run)."""
    var slot = _slot()
    return slot[].rest_gen
